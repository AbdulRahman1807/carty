# test/services/payment_refund_audit_service_test.rb
# frozen_string_literal: true

require "test_helper"

# The hourly audit reads each payment's refunds from Razorpay and records the ones the store does
# not know about (typically made from the Razorpay dashboard). These tests cover how it paginates
# and spends its request budget, and what it records for each status a refund can arrive in.
# The over-refund case and the duplicate-refund-id rule are in Batch2bReconciliationTest.
class PaymentRefundAuditServiceTest < ActiveSupport::TestCase
  setup do
    AuditRateLimit.where(bucket_hour: Time.current.utc.beginning_of_hour).delete_all

    @org = Organization.create!(name: "Test Store", slug: "test-store-#{SecureRandom.hex(4)}", is_active: true)
    @customer = User.create!(
      email_address: "cust_audit_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!", password_confirmation: "Password123!",
      role: :customer, organization: @org, name: "Audit Customer"
    )
    @order = Order.create!(
      organization: @org, user: @customer, status: "confirmed", payment_status: "paid",
      shipping_address: { "full_name" => "Customer", "address" => "123 St" }.to_json
    )
    @payment = Payment.create!(
      order: @order, amount: BigDecimal("1000.00"), currency: "INR", status: "completed",
      provider: "razorpay", gateway_payment_id: "pay_test_audit_#{SecureRandom.hex(6)}"
    )
  end

  def refund_item(id: "rfnd_#{SecureRandom.hex(6)}", amount_paise: 10_000, status: "processed", **extra)
    { "id" => id, "payment_id" => @payment.gateway_payment_id, "amount" => amount_paise, "currency" => "INR", "status" => status }.merge(extra.stringify_keys)
  end

  # A gateway whose pages come from `pages`, in order. A page that is an Exception is raised.
  def paged_gateway(*pages, configured: true)
    requests = []
    gateway = Object.new
    gateway.define_singleton_method(:configured?) { configured }
    gateway.define_singleton_method(:requests) { requests }
    gateway.define_singleton_method(:fetch_payment_refunds_page) do |payment_id:, count:, skip:, to:|
      requests << { payment_id: payment_id, count: count, skip: skip, to: to }
      page = pages.shift || []
      raise page if page.is_a?(Exception)

      page
    end
    gateway
  end

  def audit(gateway, **options)
    RazorpayGateway.stub(:for_store, gateway) { PaymentRefundAuditService.audit_payment!(payment: @payment, **options) }
  end

  def assert_flagged_for_review
    assert @payment.reload.financial_discrepancy?, "the payment is flagged as having a discrepancy"
    assert_equal "payment_requires_review", @order.reload.status
  end

  # ---------------------------------------------------------------------------
  # audit_payment!: when it does nothing, and how it pages
  # ---------------------------------------------------------------------------

  test "an unconfigured gateway is reported as incomplete without asking for anything" do
    result = audit(nil)

    assert_not result.complete?
    assert_equal :gateway_unconfigured, result.failure_reason
    assert_equal 0, result.page_count
  end

  test "a payment Razorpay never saw has nothing to audit and counts as complete" do
    @payment.update_columns(gateway_payment_id: nil)
    gateway = paged_gateway

    result = audit(gateway)

    assert result.complete?
    assert_nil result.failure_reason
    assert_equal 0, result.item_count
    assert_empty gateway.requests
  end

  test "when the hourly request budget is used up nothing is requested and the result says so" do
    gateway = paged_gateway([refund_item])

    result = AuditRateLimiter.stub(:consume_token!, false) { audit(gateway) }

    assert_not result.complete?
    assert_equal :budget_exhausted, result.failure_reason
    assert_empty gateway.requests
    assert_equal 0, @payment.refund_operations.count
  end

  test "a page that fails to load ends the audit with what was read so far, keeping the refunds already recorded" do
    first_page = [refund_item(id: "rfnd_audit_a"), refund_item(id: "rfnd_audit_b")]
    gateway = paged_gateway(first_page, Timeout::Error.new("Razorpay was too slow"))

    result = audit(gateway, limit: 2, max_pages: 5)

    assert_not result.complete?
    assert_not result.safety_cap_reached?
    assert_includes result.failure_reason.to_s, "Razorpay was too slow"
    assert_equal 2, result.page_count
    assert_equal %w[rfnd_audit_a rfnd_audit_b], result.items.pluck("id")
    assert_equal %w[rfnd_audit_a rfnd_audit_b], @payment.refund_operations.order(:id).pluck(:gateway_refund_id)
  end

  test "the audit stops at the page cap and says the list may be longer" do
    gateway = paged_gateway([refund_item(id: "rfnd_cap_1")], [refund_item(id: "rfnd_cap_2")], [refund_item(id: "rfnd_cap_3")])

    result = audit(gateway, limit: 1, max_pages: 2)

    assert_not result.complete?
    assert result.safety_cap_reached?
    assert_equal :max_page_cap_reached, result.failure_reason
    assert_equal 2, result.page_count
    assert_equal [0, 1], gateway.requests.pluck(:skip)
    assert_equal 2, @payment.refund_operations.count
  end

  test "a refund listed on two pages is recorded once" do
    gateway = paged_gateway([refund_item(id: "rfnd_dup_1"), refund_item(id: "rfnd_dup_2")], [refund_item(id: "rfnd_dup_2")])

    result = audit(gateway, limit: 2, max_pages: 5)

    assert result.complete?
    assert_equal 2, result.item_count
    assert_equal 2, @payment.refund_operations.count
  end

  test "one malformed refund is skipped and the valid ones around it are still recorded" do
    good_before = refund_item(id: "rfnd_good_1")
    malformed = refund_item(id: "not_a_refund_id")
    wrong_currency = refund_item(id: "rfnd_usd_1", currency: "USD")
    good_after = refund_item(id: "rfnd_good_2")
    gateway = paged_gateway([good_before, malformed, wrong_currency, good_after])

    result = audit(gateway)

    assert result.complete?
    assert_equal %w[rfnd_good_1 rfnd_good_2], @payment.refund_operations.order(:id).pluck(:gateway_refund_id)
  end

  test "a refund in a different currency from the payment is rejected" do
    error = assert_raises(PaymentRefundAuditService::MalformedGatewayPayloadError) do
      PaymentRefundAuditService.validate_and_sanitize_gateway_refund_payload!(@payment, refund_item(currency: "usd"))
    end
    assert_includes error.message, "Currency mismatch"
    assert PaymentRefundAuditService.validate_and_sanitize_gateway_refund_payload!(@payment, refund_item(currency: "inr"))
  end

  # ---------------------------------------------------------------------------
  # A refund the store already has a record of
  # ---------------------------------------------------------------------------

  def known_refund(status: "submitted", gateway_refund_id: "rfnd_known_#{SecureRandom.hex(4)}", amount: "300.00")
    @payment.refund_operations.create!(
      amount: BigDecimal(amount), currency: "INR", status: status, gateway_refund_id: gateway_refund_id,
      idempotency_key: "idemp_audit_#{SecureRandom.hex(6)}", observation_generation: 1
    )
  end

  # A refund the store sent whose answer was lost (a timeout): it has no Razorpay id yet, and
  # Razorpay lists it with the store's key in its notes.
  def unconfirmed_refund(status: "reconciliation_needed")
    known_refund(status: status, gateway_refund_id: nil, amount: "600.00")
  end

  test "the store's own refund awaiting its Razorpay id is matched by its key and settled, not recorded again" do
    own = unconfirmed_refund
    item = refund_item(id: "rfnd_lost_answer", amount_paise: 60_000, status: "processed", notes: { "idempotency_key" => own.idempotency_key })

    PaymentRefundAuditService.ingest_external_refund!(@payment, item)

    assert_equal 1, @payment.refund_operations.count
    own.reload
    assert_equal "processed", own.status
    assert_equal "rfnd_lost_answer", own.gateway_refund_id
    assert_not @payment.reload.financial_discrepancy
    assert_not_equal "payment_requires_review", @order.reload.status
  end

  test "the store's own refund still pending at Razorpay gets its Razorpay id and stays reserved once" do
    own = unconfirmed_refund
    item = refund_item(id: "rfnd_pending_own", amount_paise: 60_000, status: "pending", notes: { "idempotency_key" => own.idempotency_key })

    PaymentRefundAuditService.ingest_external_refund!(@payment, item)

    assert_equal 1, @payment.refund_operations.count
    own.reload
    assert_equal "submitted", own.status
    assert_equal "rfnd_pending_own", own.gateway_refund_id
    assert_equal 600.0, @payment.reload.total_reserved_refund_amount.to_f
    assert_not_equal "payment_requires_review", @order.reload.status
  end

  test "a refund the owner marked failed that Razorpay processes late is recorded once, and a second refund is flagged" do
    own = unconfirmed_refund
    own.mark_failed!("Marked failed by the store owner: Razorpay has no record of it")
    @payment.refund_operations.create!(amount: 600, currency: "INR", status: "processed", gateway_refund_id: "rfnd_second",
                                       idempotency_key: "idemp_again_#{SecureRandom.hex(4)}", observation_generation: 1)
    item = refund_item(id: "rfnd_late", amount_paise: 60_000, status: "processed", notes: { "idempotency_key" => own.idempotency_key })

    PaymentRefundAuditService.ingest_external_refund!(@payment, item)

    assert_equal 2, @payment.refund_operations.count, "the late refund is the failed one, not a new record"
    own.reload
    assert_equal "processed", own.status
    assert_equal "rfnd_late", own.gateway_refund_id
    assert_equal 1200.0, @payment.reload.total_refunded_amount.to_f
    assert @payment.financial_discrepancy
    assert_equal "payment_requires_review", @order.reload.status
  end

  test "a refund already recorded as processed is left exactly as it is" do
    known = known_refund(status: "processed")
    before = known.reload.attributes

    result = PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: known.gateway_refund_id, amount_paise: 30_000, status: "failed"))

    assert_equal known.id, result.id
    assert_equal before, known.reload.attributes
    assert_equal 1, @payment.refund_operations.count
  end

  test "a refund recorded as in flight is settled when Razorpay now reports it processed" do
    known = known_refund(amount: "300.00")

    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: known.gateway_refund_id, amount_paise: 30_000, status: "processed"))

    assert_equal "processed", known.reload.status
    assert_equal "partially_refunded", @payment.reload.status
    assert_equal 300.0, @payment.total_refunded_amount.to_f
    assert_equal 1, @payment.refund_operations.count
  end

  test "a refund recorded as in flight is failed when Razorpay now reports it failed, with its reason" do
    known = known_refund

    PaymentRefundAuditService.ingest_external_refund!(
      @payment,
      refund_item(id: known.gateway_refund_id, amount_paise: 30_000, status: "failed", error: { "description" => "Account closed" })
    )

    known.reload
    assert_equal "failed", known.status
    assert_includes known.last_error, "Account closed"
    assert_equal 0.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  test "a refund recorded as in flight only has its observed status updated while Razorpay still reports it pending" do
    known = known_refund

    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: known.gateway_refund_id, amount_paise: 30_000, status: "pending"))

    known.reload
    assert_equal "submitted", known.status
    assert_equal "pending", known.last_gateway_status
    assert_not_nil known.last_gateway_observed_at
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  # ---------------------------------------------------------------------------
  # A refund the store has never heard of
  # ---------------------------------------------------------------------------

  test "a processed refund made outside the store is recorded and counted against the payment" do
    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_ok", amount_paise: 25_000, notes: { "refund_reason" => "Goodwill" }))

    op = @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_ok")
    assert_equal "processed", op.status
    assert_equal BigDecimal("250.00"), op.amount
    assert_equal "Goodwill", op.reason
    assert_equal "ext_rfnd_rfnd_ext_ok", op.idempotency_key
    assert_not op.financial_discrepancy?
    assert_equal "partially_refunded", @payment.reload.status
    assert_not @payment.financial_discrepancy?
  end

  test "a processed outside refund that, with refunds already in flight, would exceed the payment flags it for review" do
    known_refund(amount: "700.00")

    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_over", amount_paise: 50_000))

    assert_equal "processed", @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_over").status
    assert_flagged_for_review
  end

  test "a pending outside refund is reserved against the payment" do
    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_pending", amount_paise: 20_000, status: "created"))

    op = @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_pending")
    assert_equal "submitted", op.status
    assert_not op.requires_manual_review?
    assert_equal 200.0, @payment.reload.total_reserved_refund_amount.to_f
    assert_not @payment.financial_discrepancy?
  end

  test "a pending outside refund that overcommits the payment is flagged for review" do
    known_refund(amount: "700.00")

    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_pending_over", amount_paise: 50_000, status: "pending"))

    op = @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_pending_over")
    assert_equal "submitted", op.status
    assert op.requires_manual_review?
    assert op.financial_discrepancy?
    assert_equal BigDecimal("200.00"), op.discrepancy_amount
    assert_flagged_for_review
  end

  test "a failed outside refund is recorded as failed, with Razorpay's reason, and reserves nothing" do
    PaymentRefundAuditService.ingest_external_refund!(
      @payment,
      refund_item(id: "rfnd_ext_failed", amount_paise: 20_000, status: "failed", error: { "description" => "Insufficient balance" })
    )

    op = @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_failed")
    assert_equal "failed", op.status
    assert_equal "Insufficient balance", op.last_error
    assert_equal 0.0, @payment.reload.total_reserved_refund_amount.to_f
    assert_equal 0.0, @payment.total_refunded_amount.to_f
  end

  test "a failed outside refund without a reason gets a default one" do
    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_failed_2", status: "failed"))

    assert_equal "Gateway marked external refund failed", @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_failed_2").last_error
  end

  test "an outside refund with a status nobody knows is kept for a person to look at" do
    PaymentRefundAuditService.ingest_external_refund!(@payment, refund_item(id: "rfnd_ext_odd", status: "mystery"))

    op = @payment.refund_operations.find_by!(gateway_refund_id: "rfnd_ext_odd")
    assert_equal "reconciliation_needed", op.status
    assert op.requires_manual_review?
    assert_includes op.manual_review_reason, "mystery"
  end
end
