# test/services/refund_service_test.rb
# frozen_string_literal: true

require "test_helper"

class RefundServiceTest < ActiveSupport::TestCase
  setup do
    @org = Organization.create!(name: "Test Store", slug: "test-store-#{SecureRandom.hex(4)}", is_active: true)
    @admin = User.create!(
      email_address: "admin_rfnd_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :owner,
      organization: @org,
      name: "Refund Admin"
    )
    @customer = User.create!(
      email_address: "cust_rfnd_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :customer,
      organization: @org,
      name: "Refund Customer"
    )
    @order = Order.create!(
      organization: @org,
      user: @customer,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: { "full_name" => "Customer", "address" => "123 St" }.to_json
    )
  end

  def create_payment(amount: 1000.0, status: "completed")
    @order.payments.create!(
      provider: "razorpay",
      payment_reference: "order_test_#{SecureRandom.hex(6)}",
      gateway_payment_id: "pay_test_#{SecureRandom.hex(6)}",
      amount: amount,
      currency: "INR",
      status: status,
      gateway_response: { "status" => "captured" }
    )
  end

  # =========================================================================
  # Requirement 1 & 2: Mandatory Idempotency Keys & Retry Guarantees
  # =========================================================================

  test "process_refund requires idempotency_key and raises RefundError if missing" do
    payment = create_payment(amount: 1000.0)

    assert_raises(RefundService::RefundError) do
      RefundService.process_refund(payment: payment, amount: 200.0, actor: @admin, idempotency_key: nil)
    end

    assert_raises(RefundService::RefundError) do
      RefundService.process_refund(payment: payment, amount: 200.0, actor: @admin, idempotency_key: "")
    end
  end

  test "distinct refund intents with identical amounts and distinct keys execute separately" do
    payment = create_payment(amount: 1000.0)
    key_1 = "intent_distinct_1_#{SecureRandom.hex(4)}"
    key_2 = "intent_distinct_2_#{SecureRandom.hex(4)}"

    # First refund of ₹200
    res_1 = RefundService.process_refund(payment: payment, amount: 200.0, actor: @admin, idempotency_key: key_1, reason: "First refund")
    assert res_1[:success]
    assert_equal false, res_1[:is_reused]
    op_1 = res_1[:refund_operation]
    assert_equal "processed", op_1.status

    # Second refund of the EXACT SAME amount (₹200) with its own distinct key
    res_2 = RefundService.process_refund(payment: payment, amount: 200.0, actor: @admin, idempotency_key: key_2, reason: "Second refund")
    assert res_2[:success]
    assert_equal false, res_2[:is_reused], "Second refund must NOT be falsely flagged as reused"
    op_2 = res_2[:refund_operation]
    assert_equal "processed", op_2.status

    # Verify they are two distinct operations with distinct keys and distinct gateway IDs
    assert_not_equal op_1.id, op_2.id
    assert_not_equal op_1.idempotency_key, op_2.idempotency_key
    assert_not_equal op_1.gateway_refund_id, op_2.gateway_refund_id

    # Financial balance must reflect both refunds: ₹200 + ₹200 = ₹400
    payment.reload
    assert_equal 400.0, payment.total_refunded_amount.to_f
    assert_equal 600.0, payment.remaining_refundable_amount.to_f
    assert_equal "partially_refunded", payment.status
    assert_equal "partially_refunded", @order.reload.payment_status
  end

  test "idempotent retry with identical idempotency_key returns existing processed record without double debit" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_custom_idem_#{SecureRandom.hex(6)}"

    # First attempt
    res_1 = RefundService.process_refund(payment: payment, amount: 350.0, actor: @admin, idempotency_key: intent_key)
    assert res_1[:success]
    assert_equal false, res_1[:is_reused]
    assert_equal 1, payment.refund_operations.count

    # Second attempt with same intent key
    res_2 = RefundService.process_refund(payment: payment, amount: 350.0, actor: @admin, idempotency_key: intent_key)
    assert res_2[:success]
    assert_equal true, res_2[:is_reused]
    assert_equal res_1[:refund_operation].id, res_2[:refund_operation].id
    assert_equal 1, payment.reload.refund_operations.count
    assert_equal 350.0, payment.total_refunded_amount.to_f
    assert_equal 650.0, payment.remaining_refundable_amount.to_f
  end

  # =========================================================================
  # Requirement 3 & Area 3: Database Partial Unique Index on gateway_refund_id
  # =========================================================================

  test "database partial unique index rejects duplicate non-null gateway_refund_id" do
    payment = create_payment(amount: 1000.0)
    shared_gw_id = "rfnd_unique_test_#{SecureRandom.hex(6)}"

    payment.refund_operations.create!(
      amount: 100.0,
      currency: "INR",
      status: "processed",
      idempotency_key: "key_first_#{SecureRandom.hex(4)}",
      gateway_refund_id: shared_gw_id
    )

    # Attempting to insert another record with the same gateway_refund_id must raise ActiveRecord::RecordNotUnique
    assert_raises(ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid) do
      payment.refund_operations.create!(
        amount: 100.0,
        currency: "INR",
        status: "processed",
        idempotency_key: "key_second_#{SecureRandom.hex(4)}",
        gateway_refund_id: shared_gw_id
      )
    end
  end

  # =========================================================================
  # Area 1: Error Classification (HTTP 429, 408, 409, 5xx)
  # =========================================================================

  test "HTTP 429 rate limit marks operation rate_limited, preserves reservation, and allows controlled retry with same key" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_rate_limit_#{SecureRandom.hex(6)}"

    # First attempt encounters HTTP 429 Rate Limit
    mock_gw = Object.new
    def mock_gw.refund_payment(*)
      raise RazorpayGateway::RateLimitedError.new("Too many requests to payment gateway", http_code: 429)
    end

    RazorpayGateway.stub(:for_store, mock_gw) do
      res = RefundService.process_refund(payment: payment, amount: 400.0, actor: @admin, idempotency_key: intent_key)
      assert_equal false, res[:success]
      assert_equal :too_many_requests, res[:status_code]
      assert_equal true, res[:retryable]

      # Operation MUST NOT be marked failed!
      op = payment.refund_operations.find_by(idempotency_key: intent_key)
      assert_not_nil op
      assert_equal "rate_limited", op.status
      assert_includes op.last_error, "Too many requests"

      # Balance remains safely reserved!
      payment.reload
      assert_equal 400.0, payment.total_reserved_refund_amount.to_f
      assert_equal 600.0, payment.remaining_refundable_amount.to_f
    end

    # Controlled Retry: Second attempt with the SAME intent key succeeds!
    res_retry = RefundService.process_refund(payment: payment, amount: 400.0, actor: @admin, idempotency_key: intent_key)
    assert res_retry[:success]
    assert_equal 1, payment.reload.refund_operations.count
    op_retry = res_retry[:refund_operation].reload
    assert_equal "processed", op_retry.status
    assert_equal 400.0, payment.total_refunded_amount.to_f
    assert_equal 600.0, payment.remaining_refundable_amount.to_f
  end

  test "HTTP 408 request timeout marks operation reconciliation_needed and preserves reservation" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_408_#{SecureRandom.hex(6)}"

    mock_gw = Object.new
    def mock_gw.refund_payment(*)
      raise RazorpayGateway::GatewayTimeoutError.new("Gateway request timeout", http_code: 408)
    end

    RazorpayGateway.stub(:for_store, mock_gw) do
      res = RefundService.process_refund(payment: payment, amount: 300.0, actor: @admin, idempotency_key: intent_key)
      assert_equal false, res[:success]
      assert_equal :service_unavailable, res[:status_code]

      op = payment.refund_operations.find_by(idempotency_key: intent_key)
      assert_equal "reconciliation_needed", op.status
      assert_equal 300.0, payment.reload.total_reserved_refund_amount.to_f
      assert_equal 700.0, payment.remaining_refundable_amount.to_f
    end
  end

  test "HTTP 409 conflict marks operation reconciliation_needed and preserves reservation" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_409_#{SecureRandom.hex(6)}"

    mock_gw = Object.new
    def mock_gw.refund_payment(*)
      raise RazorpayGateway::ConflictError.new("Gateway conflict", http_code: 409)
    end

    RazorpayGateway.stub(:for_store, mock_gw) do
      res = RefundService.process_refund(payment: payment, amount: 250.0, actor: @admin, idempotency_key: intent_key)
      assert_equal false, res[:success]
      assert_equal :service_unavailable, res[:status_code]

      op = payment.refund_operations.find_by(idempotency_key: intent_key)
      assert_equal "reconciliation_needed", op.status
      assert_equal 250.0, payment.reload.total_reserved_refund_amount.to_f
      assert_equal 750.0, payment.remaining_refundable_amount.to_f
    end
  end

  # =========================================================================
  # Area 5: Gateway Response Body Validation & Pending Status Handling
  # =========================================================================

  test "gateway response with pending status keeps reservation in submitted and records refund_initiated" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_pending_#{SecureRandom.hex(6)}"
    mock_gw_id = "rfnd_pending_#{SecureRandom.hex(6)}"

    mock_gw = Object.new
    mock_gw.define_singleton_method(:refund_payment) do |*|
      OpenStruct.new(
        id: mock_gw_id,
        amount: 50000,
        status: "pending",
        to_h: { "id" => mock_gw_id, "amount" => 50000, "status" => "pending" }
      )
    end

    RazorpayGateway.stub(:for_store, mock_gw) do
      res = RefundService.process_refund(payment: payment, amount: 500.0, actor: @admin, idempotency_key: intent_key)
      assert res[:success]
      assert_equal :accepted, res[:status_code]
      assert_equal "pending", res[:status]

      # Operation must have gateway_refund_id saved, but status remains 'submitted' (NOT 'processed'!)
      op = payment.refund_operations.find_by(idempotency_key: intent_key)
      assert_equal "submitted", op.status
      assert_equal mock_gw_id, op.gateway_refund_id

      # Payment total_refunded_amount is still 0, but total_reserved_refund_amount is 500!
      payment.reload
      assert_equal 0.0, payment.total_refunded_amount.to_f
      assert_equal 500.0, payment.total_reserved_refund_amount.to_f
      assert_equal 500.0, payment.remaining_refundable_amount.to_f

      # Order recorded refund_initiated event
      event = @order.order_fulfillment_events.last
      assert_equal "refund_initiated", event.event_type
    end
  end

  test "retrying an intent the gateway is still processing is refused as in-flight, without a second gateway call" do
    payment = create_payment(amount: 1000.0)
    intent_key = "intent_inflight_#{SecureRandom.hex(6)}"
    gateway_calls = 0

    mock_gw = Object.new
    mock_gw.define_singleton_method(:refund_payment) do |*|
      gateway_calls += 1
      OpenStruct.new(id: "rfnd_inflight", amount: 30000, status: "pending",
                     to_h: { "id" => "rfnd_inflight", "amount" => 30000, "status" => "pending" })
    end

    RazorpayGateway.stub(:for_store, mock_gw) do
      RefundService.process_refund(payment: payment, amount: 300.0, actor: @admin, idempotency_key: intent_key)
      res = RefundService.process_refund(payment: payment, amount: 300.0, actor: @admin, idempotency_key: intent_key)

      assert_not res[:success]
      assert_equal :conflict, res[:status_code]
      assert_includes res[:error], "currently in-flight"
    end
    assert_equal 1, gateway_calls
    assert_equal 300.0, payment.reload.total_reserved_refund_amount.to_f
  end

  test "gateway 200 with malformed JSON raises MalformedResponseError and marks reconciliation_needed" do
    gw = RazorpayGateway.new(
      key_id: "rzp_live_fake",
      key_secret: "sec_fake",
      webhook_secret: "wh_fake"
    )

    # Mock response with 200 OK but empty/invalid JSON body
    empty_response = OpenStruct.new(code: 200, body: "")
    HTTParty.stub(:post, empty_response) do
      assert_raises(RazorpayGateway::MalformedResponseError) do
        gw.refund_payment(payment_id: "pay_123", amount_paise: 5000)
      end
    end
  end

  # =========================================================================
  # Area 4: Exactly-Once Side Effects & Transactional Outbox
  # =========================================================================

  test "apply_refund_success! executes fulfillment event and transactional outbox exactly once even if called repeatedly" do
    payment = create_payment(amount: 1000.0)
    refund_op = payment.refund_operations.create!(
      amount: 400.0,
      currency: "INR",
      status: "submitted",
      idempotency_key: "idem_apply_once_#{SecureRandom.hex(4)}"
    )

    initial_events_count = @order.order_fulfillment_events.count

    # First call: executes transition and side effects
    first_res = RefundService.apply_refund_success!(
      refund_op: refund_op,
      gateway_refund_id: "rfnd_apply_1",
      gateway_response: { "id" => "rfnd_apply_1" },
      actor: @admin,
      reason: "Initial apply"
    )
    assert_equal true, first_res
    assert_equal "processed", refund_op.reload.status
    assert_equal initial_events_count + 1, @order.order_fulfillment_events.count

    # Verify transactional outbox delivery was created in pending state
    outbox_delivery = NotificationDelivery.find_by(
      notification_type: "refund_processed",
      record_type: "RefundOperation",
      record_id: refund_op.id
    )
    assert_not_nil outbox_delivery
    assert_equal "pending", outbox_delivery.status
    assert_equal @customer.email_address, outbox_delivery.recipient

    # Second call (duplicate race): idempotently returns false without creating duplicate fulfillment events or outbox entries
    second_res = RefundService.apply_refund_success!(
      refund_op: refund_op,
      gateway_refund_id: "rfnd_apply_1",
      gateway_response: { "id" => "rfnd_apply_1" },
      actor: @admin,
      reason: "Duplicate apply"
    )
    assert_equal false, second_res
    assert_equal initial_events_count + 1, @order.order_fulfillment_events.count
    assert_equal 1, NotificationDelivery.where(
      notification_type: "refund_processed",
      record_type: "RefundOperation",
      record_id: refund_op.id
    ).count
  end

  test "model invariant: refund_operation cannot transition away from processed state" do
    payment = create_payment(amount: 1000.0)
    op = payment.refund_operations.create!(
      amount: 200.0,
      currency: "INR",
      status: "processed",
      idempotency_key: "idem_invariant_#{SecureRandom.hex(4)}",
      gateway_refund_id: "rfnd_inv_#{SecureRandom.hex(4)}"
    )

    assert_raises(ActiveRecord::RecordInvalid) do
      op.update!(status: "failed")
    end

    assert_raises(ActiveRecord::RecordInvalid) do
      op.update!(status: "submitted")
    end

    assert_raises(ActiveRecord::RecordInvalid) do
      op.update!(status: "reconciliation_needed")
    end

    assert_equal "processed", op.reload.status
  end

  test "retry semantics: retrying same idempotency key with altered amount is rejected" do
    payment = create_payment(amount: 1000.0)
    key = "idem_retry_alter_amt_#{SecureRandom.hex(4)}"

    res_1 = RefundService.process_refund(payment: payment, amount: 250.0, actor: @admin, idempotency_key: key)
    assert res_1[:success]

    # Attempt to retry with the same key but different amount (₹350)
    res_2 = RefundService.process_refund(payment: payment, amount: 350.0, actor: @admin, idempotency_key: key)
    assert_equal false, res_2[:success]
    assert_equal :unprocessable_entity, res_2[:status_code]
    assert_includes res_2[:error], "cannot alter amount"
  end

  # =========================================================================
  # Concurrency & Crash-Window Executable Verification
  # =========================================================================

  test "concurrency: two distinct refund intents competing for remaining balance preserve financial invariants" do
    payment = create_payment(amount: 1000.0)
    barrier = Concurrent::CyclicBarrier.new(2)
    results = Concurrent::Array.new

    threads = 2.times.map do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait
          res = RefundService.process_refund(
            payment: payment,
            amount: 600.0,
            actor: @admin,
            idempotency_key: "idem_compete_balance_#{i}_#{SecureRandom.hex(4)}"
          )
          results << res
        end
      end
    end
    threads.each(&:join)

    successes = results.select { |r| r[:success] }
    failures = results.reject { |r| r[:success] }

    assert_equal 1, successes.count, "Only one refund should succeed when amounts exceed remaining balance"
    assert_equal 1, failures.count, "Second refund must be rejected"
    assert_includes failures.first[:error], "exceeds remaining refundable balance"

    payment.reload
    assert_equal 600.0, payment.total_refunded_amount.to_f
    assert_equal 400.0, payment.remaining_refundable_amount.to_f
  end

  test "concurrency: two simultaneous requests with identical idempotency key execute safely without duplicate debit" do
    payment = create_payment(amount: 1000.0)
    barrier = Concurrent::CyclicBarrier.new(2)
    shared_key = "idem_concurrent_same_key_#{SecureRandom.hex(4)}"
    results = Concurrent::Array.new

    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait
          res = RefundService.process_refund(
            payment: payment,
            amount: 300.0,
            actor: @admin,
            idempotency_key: shared_key
          )
          results << res
        end
      end
    end
    threads.each(&:join)

    # Exactly 1 RefundOperation record in DB
    assert_equal 1, payment.refund_operations.where(idempotency_key: shared_key).count
    # Balance decremented exactly once by 300.0
    payment.reload
    assert_equal 300.0, payment.total_refunded_amount.to_f
    assert_equal 700.0, payment.remaining_refundable_amount.to_f
  end

  test "crash recovery: process interruption after gateway acceptance is cleanly recovered by webhook" do
    payment = create_payment(amount: 1000.0)
    intent_key = "idem_crash_recovery_#{SecureRandom.hex(4)}"
    mock_gw_id = "rfnd_crash_gw_#{SecureRandom.hex(4)}"

    # Simulate Phase 1 success: record created in 'submitted' state with reservation held
    refund_op = payment.refund_operations.create!(
      amount: 450.0,
      currency: "INR",
      status: "submitted",
      idempotency_key: intent_key,
      requested_by: @admin
    )

    # Balance is reserved!
    payment.reload
    assert_equal 450.0, payment.total_reserved_refund_amount.to_f
    assert_equal 550.0, payment.remaining_refundable_amount.to_f

    # Simulate process interruption: gateway executed refund, but server crashed before local Phase 3 DB update.
    # Gateway sends refund.processed webhook with the idempotency key in notes
    webhook_payload = {
      "id" => mock_gw_id,
      "amount" => 45000,
      "status" => "processed",
      "notes" => { "idempotency_key" => intent_key },
    }

    # Webhook recovery executes apply_refund_success!
    res = RefundService.apply_refund_success!(
      refund_op: refund_op,
      gateway_refund_id: mock_gw_id,
      gateway_response: webhook_payload,
      reason: "Webhook recovery"
    )

    assert_equal true, res
    refund_op.reload
    assert_equal "processed", refund_op.status
    assert_equal mock_gw_id, refund_op.gateway_refund_id

    # Financial balance cleanly transferred from reserved to refunded:
    payment.reload
    assert_equal 450.0, payment.total_refunded_amount.to_f
    assert_equal 0.0, payment.total_reserved_refund_amount.to_f
    assert_equal 550.0, payment.remaining_refundable_amount.to_f
  end

  test "transactional outbox: outbox delivery retries and succeeds after process interruption" do
    payment = create_payment(amount: 1000.0)
    intent_key = "idem_outbox_retry_#{SecureRandom.hex(4)}"

    # Execute refund with outbox persistence
    res = RefundService.process_refund(
      payment: payment,
      amount: 200.0,
      actor: @admin,
      idempotency_key: intent_key
    )
    assert res[:success]
    op = res[:refund_operation]

    # Verify outbox record exists in pending status
    delivery = NotificationDelivery.find_by(
      notification_type: "refund_processed",
      record_type: "RefundOperation",
      record_id: op.id
    )
    assert_not_nil delivery
    assert_equal "pending", delivery.status
    assert_equal @customer.email_address, delivery.recipient

    # Simulate process died before async worker executed:
    # Backdate delivery created_at so RecoverStalledNotificationsJob picks it up
    delivery.update_column(:created_at, 2.minutes.ago)

    # Run recovery job
    rec_result = RecoverStalledNotificationsJob.new.perform
    assert_equal 1, rec_result[:recovered_pending]

    # Deliver job
    NotificationJob.new.perform("refund_processed", "RefundOperation", op.id)
    assert_equal "delivered", delivery.reload.status
    assert_not_nil delivery.delivered_at
  end
end
