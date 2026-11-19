require "test_helper"

class CreditNoteIssuerTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:default)
    @org.update!(business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @admin = users(:admin)
  end

  # A paid, invoiced order priced by the GST engine (59.98 goods + 50 shipping, GST-inclusive).
  def paid_order
    order = Order.create!(user: users(:customer), organization: @org,
                          shipping_address: { state: "Karnataka", city: "Bengaluru", zip_code: "560001", country: "IN" }.to_json)
    order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name,
                              price: @variant.price, quantity: 2, gst_rate: 0.18)
    order.reload
    payment = order.payments.create!(provider: "razorpay", payment_reference: "order_cn_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")
    order.with_lock { payment.with_lock { PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: "pay_#{payment.id}") } }
    [order.reload, payment.reload]
  end

  def refund!(payment, amount, key = "cn-test-#{SecureRandom.hex(6)}")
    result = RefundService.process_refund(payment: payment, amount: amount, reason: "Customer return", actor: @admin, idempotency_key: key)
    assert result[:success], result[:error]
    result[:refund_operation]
  end

  test "a full refund issues one credit note reversing the whole invoice" do
    order, payment = paid_order
    assert order.invoice_number.present?
    tax = order.pricing_details["tax_details"]

    refund!(payment, payment.amount)
    note = order.credit_notes.sole

    assert_match %r{\ACN/\d{2}-\d{2}/\d+\z}, note.credit_note_number
    assert_operator note.credit_note_number.length, :<=, 16
    assert_equal order.invoice_number, note.original_invoice_number
    assert_equal payment.amount, note.amount
    assert_equal BigDecimal(tax["tax_amount"].to_s), note.tax_amount
    assert_equal BigDecimal(tax["taxable_amount"].to_s), note.taxable_value
    assert_equal BigDecimal(tax.dig("components", "cgst").to_s), note.cgst
    assert_equal BigDecimal(tax.dig("components", "sgst").to_s), note.sgst
    assert_equal "intra_state", note.supply_type
  end

  test "partial refunds never drift: their credit notes sum exactly to the invoice" do
    order, payment = paid_order
    tax = order.pricing_details["tax_details"]

    refund!(payment, 33.33)
    refund!(payment, 33.33)
    refund!(payment, payment.reload.remaining_refundable_amount)

    notes = order.credit_notes.order(:id)
    assert_equal 3, notes.size
    assert_equal BigDecimal(tax["tax_amount"].to_s), notes.sum(:tax_amount)
    assert_equal BigDecimal(tax["taxable_amount"].to_s), notes.sum(:taxable_value)
    assert_equal order.total, notes.sum(:amount)
    numbers = notes.map { |n| n.credit_note_number.split("/").last.to_i }
    assert_equal numbers.sort, numbers
    assert_equal numbers.first + 2, numbers.last
  end

  # Regression from the live Razorpay test-mode refund: ₹1 off a ₹235.99 invoice reversed
  # tax 0.15 but CGST 0.08 + SGST 0.08 = 0.16 when each component was rounded independently.
  test "every credit note's CGST + SGST + IGST equals its tax, and the series sums to the invoice" do
    order, payment = paid_order
    gross = BigDecimal("235.99")
    taxable = (gross / BigDecimal("1.18")).round(2)
    tax = gross - taxable
    cgst = (tax / 2).round(2)
    order.update_columns(total: gross, tax: tax, pricing_details: order.pricing_details.merge(
      "tax_details" => { "regime" => "GST", "inclusive" => true, "taxable_amount" => taxable.to_f, "tax_amount" => tax.to_f,
                         "supply_type" => "intra_state", "components" => { "cgst" => cgst.to_f, "sgst" => (tax - cgst).to_f, "igst" => 0.0 }, }
    ))
    payment.update_columns(amount: gross)

    [1, 1, 0.37, 50, 183.62].each { |amt| refund!(payment.reload, amt) }

    notes = order.reload.credit_notes.order(:id)
    assert_equal 5, notes.size
    notes.each do |n|
      assert_equal n.tax_amount, n.cgst + n.sgst + n.igst, "#{n.credit_note_number}: components must sum to tax"
    end
    first = notes.first
    assert_equal BigDecimal("0.15"), first.tax_amount
    assert_equal BigDecimal("0.07"), first.sgst
    assert_equal tax, notes.sum(:tax_amount)
    assert_equal cgst, notes.sum(:cgst)
    assert_equal tax - cgst, notes.sum(:sgst)
  end

  test "inter-state credit notes carry all tax as IGST" do
    order, payment = paid_order
    order.update_columns(pricing_details: order.pricing_details.deep_merge(
      "tax_details" => { "supply_type" => "inter_state", "components" => { "cgst" => 0.0, "sgst" => 0.0, "igst" => order.tax.to_f } }
    ))
    refund!(payment, 7.77)
    note = order.reload.credit_notes.sole
    assert_equal note.tax_amount, note.igst
    assert_equal 0, note.cgst + note.sgst
  end

  test "credit notes are immutable" do
    _order, payment = paid_order
    refund!(payment, 10)
    note = CreditNote.last
    assert_raises(ActiveRecord::ReadOnlyRecord) { note.update!(tax_amount: 0) }
    assert_not note.destroy
  end

  test "orders without a tax invoice get no credit note" do
    order, payment = paid_order
    order.update_columns(invoice_number: nil)
    refund!(payment, 10)
    assert_empty order.credit_notes
  end

  test "refund.processed webhook issues the credit note exactly once" do
    order, payment = paid_order
    op = payment.refund_operations.create!(amount: 20, currency: "INR", status: "submitted", idempotency_key: "wh-cn-#{SecureRandom.hex(4)}")
    2.times do
      RefundService.apply_refund_success!(refund_op: op, gateway_refund_id: "rfnd_wh_1", gateway_response: { "id" => "rfnd_wh_1" })
    end
    assert_equal 1, order.credit_notes.count
  end

  test "refunding a duplicate payment settles the duplicate only: no credit note, order untouched" do
    order, original = paid_order
    dup = order.payments.create!(provider: "razorpay", payment_reference: "order_dup_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")
    outcome = order.with_lock { dup.with_lock { PaymentConfirmation.apply!(order: order, payment: dup, gateway_payment_id: "pay_dup") } }
    assert_equal :duplicate, outcome
    assert_equal "confirmed", order.reload.status

    refund!(dup.reload, dup.amount)

    order.reload
    assert_empty order.credit_notes
    assert_equal "paid", order.payment_status
    assert_equal "confirmed", order.status
    assert_equal "refunded", dup.reload.status
    assert_not dup.requires_manual_review, "a fully refunded duplicate leaves the review queue"
    assert_equal "completed", original.reload.status
  end

  test "stores can auto-refund duplicate payments" do
    @org.update!(business_settings: @org.business_settings.merge("auto_refund_duplicate_payments" => true))
    order, _original = paid_order
    dup = order.payments.create!(provider: "razorpay", payment_reference: "order_dup_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")

    perform_enqueued_jobs(only: RefundDuplicatePaymentJob) do
      order.with_lock { dup.with_lock { PaymentConfirmation.apply!(order: order, payment: dup, gateway_payment_id: "pay_dup2") } }
    end

    assert_equal "refunded", dup.reload.status
    assert_equal "paid", order.reload.payment_status
    assert_empty order.credit_notes
  end
end

class PaymentReviewsControllerTest < ActionDispatch::IntegrationTest
  test "admins see duplicate payments awaiting refund; customers cannot" do
    org = organizations(:default)
    order = Order.create!(user: users(:customer), organization: org, shipping_address: "{}")
    order.update_columns(total: 100, status: "confirmed", payment_status: "paid")
    original = order.payments.create!(provider: "razorpay", payment_reference: "order_pr_1", amount: 100, currency: "INR", status: "completed")
    order.payments.create!(provider: "razorpay", payment_reference: "order_pr_2", amount: 100, currency: "INR", status: "completed",
                           duplicate_of_payment_id: original.id, requires_manual_review: true)

    get "/api/v1/admin/payment_reviews", params: { kind: "duplicate" }, headers: auth_headers_for(users(:admin))
    assert_response :success
    rows = response.parsed_body.dig("data", "data")
    assert_equal 1, rows.size
    assert_equal original.id, rows.first["duplicate_of_payment_id"]

    get "/api/v1/admin/payment_reviews", headers: auth_headers_for(users(:customer))
    assert_response :forbidden
  end
end
