require "test_helper"

# Real commits on separate connections (no transactional wrapper), so this verifies that a
# credit note is actually persisted and that every path which can complete the same refund —
# reconciliation job, refund.processed webhook, webhook replay, a second reconciliation run, and
# two workers at the same moment — results in exactly ONE credit note and one number.
class CreditNoteIdempotencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  # Shape of the real Razorpay test-mode refund entity (rfnd_Ty1dQm7xW9bWs4, fetched 2026-11-09).
  def razorpay_refund_entity(refund_id, payment_id, amount_paise, idempotency_key)
    {
      "id" => refund_id, "entity" => "refund", "amount" => amount_paise, "currency" => "INR",
      "payment_id" => payment_id, "notes" => { "idempotency_key" => idempotency_key, "refund_reason" => "Customer return" },
      "receipt" => nil, "acquirer_data" => { "arn" => nil }, "created_at" => Time.current.to_i, "batch_id" => nil,
      "status" => "processed", "speed_processed" => "normal", "speed_requested" => "normal",
    }
  end

  setup do
    @org = Organization.create!(name: "CN Idem #{SecureRandom.hex(3)}", slug: "cn-idem-#{SecureRandom.hex(4)}", is_active: true, status: "published",
                                business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
    @user = User.create!(email_address: "cn-idem-#{SecureRandom.hex(4)}@example.com", password: "password123", role: "customer", organization: @org)
    @order = Order.create!(user: @user, organization: @org, shipping_address: "{}")
    @order.update_columns(
      total: 235.99, subtotal: 235.99, tax: 36.0, status: "confirmed", payment_status: "paid",
      invoice_number: "INV/26-27/000001", invoiced_at: Time.current,
      pricing_details: { "tax_details" => { "regime" => "GST", "inclusive" => true, "taxable_amount" => 199.99, "tax_amount" => 36.0,
                                            "supply_type" => "intra_state", "components" => { "cgst" => 18.0, "sgst" => 18.0, "igst" => 0.0 }, } }
    )
    @payment = @order.payments.create!(provider: "razorpay", payment_reference: "order_idem_#{SecureRandom.hex(4)}",
                                       gateway_payment_id: "pay_idem_#{SecureRandom.hex(4)}", amount: 235.99, currency: "INR", status: "completed")
    @refund_id = "rfnd_idem_#{SecureRandom.hex(4)}"
    @op = @payment.refund_operations.create!(amount: 1, currency: "INR", status: "submitted", gateway_refund_id: @refund_id,
                                             idempotency_key: "idem-#{SecureRandom.hex(6)}", reason: "Customer return")
    @entity = razorpay_refund_entity(@refund_id, @payment.gateway_payment_id, 100, @op.idempotency_key)
  end

  teardown do
    ids = { order: @order&.id, payment: @payment&.id }
    CreditNote.where(order_id: ids[:order]).delete_all # immutable rows: bypass callbacks for cleanup
    NotificationDelivery.where(record_type: "RefundOperation", record_id: @op&.id).delete_all
    PaymentEvent.where(payment_id: ids[:payment]).delete_all
    RefundOperation.where(payment_id: ids[:payment]).delete_all
    Payment.where(id: ids[:payment]).delete_all
    OrderFulfillmentEvent.where(order_id: ids[:order]).delete_all
    Order.where(id: ids[:order]).delete_all
    InvoiceSequence.where(org_id: @org&.id).delete_all
    Cart.where(user_id: @user&.id).delete_all
    User.where(id: @user&.id).delete_all
    Organization.where(id: @org&.id).delete_all
  end

  def gateway_returning(entity)
    gw = RazorpayGateway.new(key_id: FakeRazorpayGateway::KEY_ID, key_secret: FakeRazorpayGateway::KEY_SECRET,
                             webhook_secret: FakeRazorpayGateway::WEBHOOK_SECRET)
    gw.define_singleton_method(:fetch_refund) { |_id| OpenStruct.new(entity.merge(to_h: entity)) }
    gw
  end

  def post_refund_webhook!(event_id)
    raw = { "event" => "refund.processed", "event_id" => event_id,
            "payload" => { "refund" => { "entity" => @entity }, "payment" => { "entity" => { "id" => @payment.gateway_payment_id } } }, }.to_json
    sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw)
    post "/api/v1/payments/webhook", params: raw, headers: { "X-Razorpay-Signature" => sig, "Content-Type" => "application/json", "X-Store-Slug" => @org.slug }
  end

  def committed_credit_notes
    # Fresh connection + no query cache: proves the rows were committed, not just visible in-transaction.
    Thread.new { ActiveRecord::Base.connection_pool.with_connection { CreditNote.uncached { CreditNote.where(order_id: @order.id).to_a } } }.value
  end

  test "reconciliation, webhook, replay and re-reconciliation together issue exactly one persisted credit note" do
    RazorpayGateway.stub(:for_store, gateway_returning(@entity)) do
      assert_equal :processed, RefundReconciliationService.reconcile_single_operation!(@op)
    end
    post_refund_webhook!("evt_idem_1")
    assert_response :success
    post_refund_webhook!("evt_idem_1") # exact replay
    post_refund_webhook!("evt_idem_2") # same refund, new event id
    RazorpayGateway.stub(:for_store, gateway_returning(@entity)) do
      RefundReconciliationService.reconcile_single_operation!(@op.reload)
    end

    notes = committed_credit_notes
    assert_equal 1, notes.size
    note = notes.first
    assert_equal "INV/26-27/000001", note.original_invoice_number
    assert_equal BigDecimal("1"), note.amount
    assert_equal note.tax_amount, note.cgst + note.sgst + note.igst
    assert_equal 1, InvoiceSequence.find_by(org_id: @org.id, document_type: "credit_note").last_number, "no number may be burned"
    assert_equal "processed", @op.reload.status
    assert_equal "partially_refunded", @payment.reload.status
    assert_equal 1, NotificationDelivery.where(record_type: "RefundOperation", record_id: @op.id, notification_type: "refund_processed").count
  end

  test "two workers completing the same refund at the same moment issue one credit note" do
    barrier = Concurrent::CyclicBarrier.new(2)
    errors = Concurrent::Array.new
    threads = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          op = RefundOperation.find(@op.id)
          barrier.wait
          RefundService.apply_refund_success!(refund_op: op, gateway_refund_id: @refund_id, gateway_response: @entity)
        rescue StandardError => e
          errors << e
        end
      end
    end
    threads.each(&:join)

    assert_empty errors.map(&:message)
    assert_equal 1, committed_credit_notes.size
    assert_equal 1, InvoiceSequence.find_by(org_id: @org.id, document_type: "credit_note").last_number
  end
end
