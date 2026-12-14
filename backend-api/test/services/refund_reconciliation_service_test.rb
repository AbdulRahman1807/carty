# test/services/refund_reconciliation_service_test.rb
# frozen_string_literal: true

require "test_helper"

# How the poller settles a refund that Razorpay never confirmed: what it does for each answer
# (or failure to answer), and how soon it tries again. The lease, stale-observation and
# duplicate-refund-id rules are in Batch2bReconciliationTest.
class RefundReconciliationServiceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    # The sweep claims whatever is eligible, so start from a table with nothing open.
    RefundOperation.where(status: %w[submitted reconciliation_needed rate_limited]).update_all(status: "processed")

    @org = Organization.create!(name: "Test Store", slug: "test-store-#{SecureRandom.hex(4)}", is_active: true)
    @customer = User.create!(
      email_address: "cust_recon_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!", password_confirmation: "Password123!",
      role: :customer, organization: @org, name: "Reconciliation Customer"
    )
    @order = Order.create!(
      organization: @org, user: @customer, status: "confirmed", payment_status: "paid",
      shipping_address: { "full_name" => "Customer", "address" => "123 St" }.to_json
    )
    @payment = Payment.create!(
      order: @order, amount: BigDecimal("1000.00"), currency: "INR", status: "completed",
      provider: "razorpay", gateway_payment_id: "pay_test_recon_#{SecureRandom.hex(6)}"
    )
  end

  def open_refund(status: "submitted", amount: "300.00", gateway_refund_id: "rfnd_recon_#{SecureRandom.hex(4)}", **attributes)
    @payment.refund_operations.create!(
      amount: BigDecimal(amount), currency: "INR", status: status,
      idempotency_key: "idemp_recon_#{SecureRandom.hex(6)}",
      gateway_refund_id: gateway_refund_id, observation_generation: 1, **attributes
    )
  end

  # A gateway double. Anything passed as a Proc is called; anything else is returned.
  def gateway(configured: true, fetch_refund: nil, fetch_all_payment_refunds: nil)
    double = Object.new
    double.define_singleton_method(:configured?) { configured }
    double.define_singleton_method(:fetch_refund) { |id| fetch_refund.respond_to?(:call) ? fetch_refund.call(id) : fetch_refund }
    double.define_singleton_method(:fetch_all_payment_refunds) { |**args| fetch_all_payment_refunds.respond_to?(:call) ? fetch_all_payment_refunds.call(args) : fetch_all_payment_refunds }
    double
  end

  def reconcile(operation, with:)
    RazorpayGateway.stub(:for_store, with) { RefundReconciliationService.reconcile_single_operation!(operation) }
  end

  def assert_retry_in(expected, operation, message = nil)
    assert_in_delta expected.from_now.to_f, operation.reload.next_reconciliation_at.to_f, 5, message || "next attempt should be #{expected.inspect} away"
    assert_nil operation.claim_token, "the claim is given back"
    assert_nil operation.claim_expires_at
  end

  # ---------------------------------------------------------------------------
  # Asking Razorpay fails
  # ---------------------------------------------------------------------------

  test "an unconfigured gateway leaves the refund alone and retries in 15 minutes" do
    op = open_refund

    assert_equal :gateway_unconfigured, reconcile(op, with: nil)

    assert_equal "submitted", op.reload.status
    assert_retry_in 15.minutes, op
  end

  test "a gateway that reports itself unconfigured is treated the same" do
    op = open_refund

    assert_equal :gateway_unconfigured, reconcile(op, with: gateway(configured: false))

    assert_retry_in 15.minutes, op
  end

  test "a network timeout or a rate limit is transient: the refund keeps its status and is retried in 5 minutes" do
    [RazorpayGateway::NetworkTimeoutError, RazorpayGateway::RateLimitedError].each do |error_class|
      op = open_refund
      fetching = gateway(fetch_refund: ->(_) { raise error_class.new("try later", http_code: 429) })

      assert_equal :transient_error, reconcile(op, with: fetching), error_class.name

      assert_equal "submitted", op.reload.status
      assert_retry_in 5.minutes, op, error_class.name
    end
  end

  test "any other gateway failure is reported and retried in 10 minutes" do
    op = open_refund
    fetching = gateway(fetch_refund: ->(_) { raise RazorpayGateway::ClientError.new("Refund not found", http_code: 404) })

    result = nil
    assert_error_reported(RazorpayGateway::ClientError) { result = reconcile(op, with: fetching) }

    assert_equal :gateway_error, result
    assert_equal "submitted", op.reload.status
    assert_retry_in 10.minutes, op
  end

  # ---------------------------------------------------------------------------
  # Razorpay answers
  # ---------------------------------------------------------------------------

  test "a processed refund is settled: the refund, payment and order show the money went back" do
    op = open_refund(amount: "300.00")
    fetching = gateway(fetch_refund: ->(id) { { "id" => id, "status" => "processed", "amount" => 30_000, "payment_id" => @payment.gateway_payment_id } })

    assert_equal :processed, reconcile(op, with: fetching)

    op.reload
    assert_equal "processed", op.status
    assert_nil op.claim_token
    assert_equal "partially_refunded", @payment.reload.status
    assert_equal 300.0, @payment.total_refunded_amount.to_f
    assert_equal "partially_refunded", @order.reload.payment_status
  end

  test "a failed refund is marked failed with Razorpay's reason, and its reservation is released" do
    op = open_refund(amount: "300.00")
    fetching = gateway(fetch_refund: ->(id) { { "id" => id, "status" => "failed", "error" => { "description" => "Beneficiary bank rejected the refund" } } })

    assert_equal :failed, reconcile(op, with: fetching)

    op.reload
    assert_equal "failed", op.status
    assert_includes op.last_error, "Beneficiary bank rejected the refund"
    assert_equal 2, op.observation_generation
    assert_equal 0.0, @payment.reload.total_reserved_refund_amount.to_f
    assert_equal 1000.0, @payment.remaining_refundable_amount.to_f
  end

  test "a failed refund without a stated reason still fails with a default one" do
    op = open_refund
    fetching = gateway(fetch_refund: ->(id) { { "id" => id, "status" => "failed" } })

    assert_equal :failed, reconcile(op, with: fetching)

    assert_includes op.reload.last_error, "Gateway marked refund failed"
  end

  test "a refund still pending at Razorpay stays submitted, keeps its reservation and is checked again in 5 minutes" do
    %w[pending created queued].each do |status|
      op = open_refund(amount: "100.00")
      fetching = gateway(fetch_refund: ->(id) { { "id" => id, "status" => status } })

      assert_equal :retained_submitted, reconcile(op, with: fetching), status

      op.reload
      assert_equal "submitted", op.status, status
      assert_equal status, op.last_gateway_status
      assert_retry_in 5.minutes, op, status
    end
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  test "a status nobody knows is quarantined for a person to look at" do
    op = open_refund
    fetching = gateway(fetch_refund: ->(id) { { "id" => id, "status" => "teleported" } })

    assert_equal :unknown_quarantined, reconcile(op, with: fetching)

    op.reload
    assert_equal "reconciliation_needed", op.status
    assert op.requires_manual_review?
    assert_equal "Unknown provider status: teleported", op.manual_review_reason
    assert_equal "teleported", op.last_gateway_status
    assert_retry_in 30.minutes, op
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f, "the reservation is kept"
  end

  # ---------------------------------------------------------------------------
  # No refund id yet: find the refund among the payment's refunds by its idempotency key
  # ---------------------------------------------------------------------------

  def listing(*items)
    RazorpayGateway::PaginationResult.new(
      items: items, complete: true, item_count: items.size, page_count: 1, safety_cap_reached: false, failure_reason: nil
    )
  end

  test "a refund sent without an id is found by the idempotency key Razorpay stored in its notes" do
    op = open_refund(gateway_refund_id: nil, amount: "200.00")
    found = { "id" => "rfnd_found_1", "status" => "processed", "amount" => 20_000, "notes" => { "idempotency_key" => op.idempotency_key } }
    other = { "id" => "rfnd_other", "status" => "processed", "notes" => { "idempotency_key" => "someone_else" } }
    asked = nil
    searching = gateway(fetch_all_payment_refunds: ->(args) { asked = args; listing(other, found) })

    assert_equal :processed, reconcile(op, with: searching)

    assert_equal @payment.gateway_payment_id, asked[:payment_id]
    op.reload
    assert_equal "processed", op.status
    assert_equal "rfnd_found_1", op.gateway_refund_id
  end

  test "a rate-limited refund Razorpay has no record of is sent again with the same key, and settles" do
    op = open_refund(status: "rate_limited", gateway_refund_id: nil, amount: "200.00")
    sent = nil
    retrying = gateway(fetch_all_payment_refunds: listing)
    retrying.define_singleton_method(:refund_payment) do |**args|
      sent = args
      { "id" => "rfnd_resent_1", "status" => "processed", "amount" => 20_000 }
    end

    assert_equal :resubmitted, reconcile(op, with: retrying)

    assert_equal op.idempotency_key, sent[:idempotency_key]
    op.reload
    assert_equal "processed", op.status
    assert_equal "rfnd_resent_1", op.gateway_refund_id
    assert_equal 200.0, @payment.reload.total_refunded_amount.to_f
  end

  test "a refund rate-limited again waits longer before the next try" do
    op = open_refund(status: "rate_limited", gateway_refund_id: nil)
    throttled = gateway(fetch_all_payment_refunds: listing)
    throttled.define_singleton_method(:refund_payment) { |**| raise RazorpayGateway::RateLimitedError.new("slow down", http_code: 429) }

    reconcile(op, with: throttled)
    first_wait = op.reload.next_reconciliation_at - Time.current
    reconcile(op.tap { |o| o.update_columns(next_reconciliation_at: nil) }, with: throttled)
    second_wait = op.reload.next_reconciliation_at - Time.current

    assert_equal "rate_limited", op.status
    assert_operator first_wait, :>, 60
    assert_operator second_wait, :>, first_wait
  end

  test "a refund left unresolved for 10 minutes tells the store team" do
    op = open_refund(status: "reconciliation_needed", gateway_refund_id: nil, created_at: 11.minutes.ago)

    assert_enqueued_with(job: NotificationJob, args: ["staff_refund_attention", "RefundOperation", op.id, {}, ""]) do
      reconcile(op, with: gateway(fetch_all_payment_refunds: listing))
    end
  end

  test "a refund is also found when Razorpay returns the idempotency key at the top level" do
    op = open_refund(gateway_refund_id: nil)
    found = { "id" => "rfnd_found_2", "status" => "pending", "idempotency_key" => op.idempotency_key }
    searching = gateway(fetch_all_payment_refunds: ->(_) { listing(found) })

    assert_equal :retained_submitted, reconcile(op, with: searching)
  end

  test "a refund Razorpay has no record of, only minutes after it was sent, keeps its reservation and is looked up again in 5 minutes" do
    op = open_refund(gateway_refund_id: nil)
    searching = gateway(fetch_all_payment_refunds: ->(_) { listing })

    assert_equal :pending_at_gateway, reconcile(op, with: searching)

    assert_equal "submitted", op.reload.status
    assert_retry_in 5.minutes, op
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  test "a refund Razorpay still has no record of after more than 10 minutes is escalated, with its reservation kept" do
    op = open_refund(gateway_refund_id: nil, created_at: 11.minutes.ago)
    searching = gateway(fetch_all_payment_refunds: ->(_) { listing })

    assert_equal :reconciliation_needed, reconcile(op, with: searching)

    op.reload
    assert_equal "reconciliation_needed", op.status
    assert_equal 2, op.observation_generation
    assert_retry_in 15.minutes, op
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  test "the 10 minute limit is measured from when the refund was created" do
    just_inside = open_refund(gateway_refund_id: nil, created_at: 9.minutes.ago)
    searching = gateway(fetch_all_payment_refunds: ->(_) { listing })

    assert_equal :pending_at_gateway, reconcile(just_inside, with: searching)
  end

  # ---------------------------------------------------------------------------
  # Leases
  # ---------------------------------------------------------------------------

  test "a refund another worker is holding is left alone" do
    op = open_refund(claim_token: "held-by-another-worker", claim_expires_at: 1.minute.from_now)
    fetching = gateway(fetch_refund: ->(_) { flunk "Razorpay must not be called" })

    assert_equal :already_leased, reconcile(op, with: fetching)

    assert_equal "held-by-another-worker", op.reload.claim_token
  end

  test "a lease that was taken over while the gateway was being asked changes nothing" do
    op = open_refund
    claimed, token, generation = RefundReconciliationService.claim_next_candidate!
    assert_equal op.id, claimed.id
    RefundOperation.where(id: op.id).update_all(claim_token: "taken-over-by-another-worker")

    result = RefundReconciliationService.converge_state!(claimed, token, generation, { "id" => op.gateway_refund_id, "status" => "processed" }, "processed")

    assert_equal :lease_mismatch, result
    op.reload
    assert_equal "submitted", op.status
    assert_equal "taken-over-by-another-worker", op.claim_token
    assert_equal 0.0, @payment.reload.total_refunded_amount.to_f
  end

  # ---------------------------------------------------------------------------
  # Failures while reconciling
  # ---------------------------------------------------------------------------

  test "a failure on one refund gives its claim back and is raised to the caller" do
    op = open_refund

    RefundReconciliationService.stub(:process_claimed_operation!, ->(*) { raise "database went away" }) do
      error = assert_raises(RuntimeError) { RefundReconciliationService.reconcile_single_operation!(op) }
      assert_equal "database went away", error.message
    end

    assert_equal "submitted", op.reload.status
    assert_retry_in 5.minutes, op
  end

  test "the sweep gives back the claim of a refund that fails, reports it, and does not count it" do
    op = open_refund

    count = nil
    assert_error_reported(RuntimeError) do
      RefundReconciliationService.stub(:process_claimed_operation!, ->(*) { raise "database went away" }) do
        count = RefundReconciliationService.reconcile_pending_operations!
      end
    end

    assert_equal 0, count
    assert_equal "submitted", op.reload.status
    assert_retry_in 5.minutes, op
  end

  test "the sweep stops after the limit and reports how many refunds it reconciled" do
    first = open_refund
    second = open_refund
    third = open_refund
    handled = []

    count = RefundReconciliationService.stub(:process_claimed_operation!, ->(op, *) { handled << op.id; :processed }) do
      RefundReconciliationService.reconcile_pending_operations!(limit: 2)
    end

    assert_equal 2, count
    assert_equal 2, handled.size
    assert_equal [first.id, second.id], handled, "oldest first"
    assert_nil third.reload.claim_token, "the third was never claimed"
  end

  test "a rate-limited refund is not sent again while Razorpay's refund list can't be read in full" do
    op = open_refund(status: "rate_limited", gateway_refund_id: nil, created_at: 1.hour.ago)
    partial = RazorpayGateway::PaginationResult.new(items: [], complete: false, item_count: 0, page_count: 0,
                                                    safety_cap_reached: false, failure_reason: "timeout")

    RefundService.stub(:resubmit, ->(*) { flunk "must not resubmit" }) do
      assert_equal :incomplete_listing, reconcile(op, with: gateway(fetch_all_payment_refunds: partial))
    end

    assert_equal "rate_limited", op.reload.status
    assert_retry_in 5.minutes, op
  end
end
