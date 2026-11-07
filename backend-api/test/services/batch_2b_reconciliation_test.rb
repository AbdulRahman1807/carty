# test/services/batch_2b_reconciliation_test.rb
# frozen_string_literal: true

require "test_helper"

class Batch2bReconciliationTest < ActiveSupport::TestCase
  setup do
    # rubocop:disable Rails/SkipsModelValidations
    RefundOperation.where(status: %w[submitted reconciliation_needed rate_limited]).update_all(status: "processed")
    # rubocop:enable Rails/SkipsModelValidations
    @org = Organization.create!(name: "Test Store", slug: "test-store-#{SecureRandom.hex(4)}", is_active: true)
    @customer = User.create!(
      email_address: "cust_batch2b_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :customer,
      organization: @org,
      name: "Batch 2B Customer"
    )
    @order = Order.create!(
      organization: @org,
      user: @customer,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: { "full_name" => "Customer", "address" => "123 St" }.to_json
    )
    @payment = Payment.create!(
      order: @order,
      amount: BigDecimal("1000.00"),
      currency: "INR",
      status: "completed",
      provider: "razorpay",
      gateway_payment_id: "pay_test_batch2b_#{SecureRandom.hex(6)}"
    )
  end

  # Scenario 1 & 4.2: AuditRateLimiter atomic token allocation and fixed UTC hour
  test "AuditRateLimiter consumes tokens atomically and respects hourly budget" do
    bucket_hour = Time.current.utc.beginning_of_hour
    AuditRateLimit.where(bucket_hour: bucket_hour).delete_all

    # Consume up to custom limit
    assert AuditRateLimiter.consume_token!(max_hourly: 2)
    assert AuditRateLimiter.consume_token!(max_hourly: 2)
    assert_not AuditRateLimiter.consume_token!(max_hourly: 2), "Should reject 3rd request when limit is 2"

    # Token release for confirmed local failure
    AuditRateLimiter.release_token!
    assert AuditRateLimiter.consume_token!(max_hourly: 2), "Should re-acquire token after release"
  end

  # Scenario 2 & 4.3: External refund exceeding payment amount triggers over-refund discrepancy
  test "External refund exceeding payment amount flags discrepancy and blocks further refunds" do
    # Payment amount is 1000.00. Inject external processed refund of 1200.00 (120,000 paise)
    payload = {
      "id" => "rfnd_goodwill_1200",
      "payment_id" => @payment.gateway_payment_id,
      "amount" => 120000,
      "currency" => "INR",
      "status" => "processed",
      "notes" => { "refund_reason" => "Goodwill over-refund" },
    }

    assert_nothing_raised do
      PaymentRefundAuditService.ingest_external_refund!(@payment, payload)
    end

    @payment.reload
    assert @payment.financial_discrepancy?, "Payment should be flagged with financial_discrepancy"
    assert_equal "partially_refunded", @payment.status, "Payment must NOT be marked refunded when over-refunded"
    assert_equal "payment_requires_review", @payment.order.status

    op = @payment.refund_operations.find_by(gateway_refund_id: "rfnd_goodwill_1200")
    assert op.present?
    assert op.financial_discrepancy?
    assert_equal BigDecimal("200.00"), op.discrepancy_amount

    # Verify Hard Refund Blocking Guard: attempt to initiate refund on discrepant payment
    res = RefundService.process_refund(
      payment: @payment,
      amount: 50.00,
      idempotency_key: "idemp_test_block_#{SecureRandom.hex(4)}"
    )
    assert_not res[:success]
    assert_includes res[:error], "active financial discrepancy"
  end

  # Scenario 3 & 4.4: In-flight GET returns older state after webhook advanced observation_generation
  test "Monotonic observation_generation discards stale GET result" do
    op = @payment.refund_operations.create!(
      amount: BigDecimal("300.00"),
      currency: "INR",
      status: "submitted",
      idempotency_key: "idemp_test_monotonic_#{SecureRandom.hex(4)}",
      gateway_refund_id: "rfnd_mono_#{SecureRandom.hex(4)}",
      observation_generation: 1
    )

    # Worker claims op in Phase 1
    claimed_op, claim_token, captured_gen = RefundReconciliationService.claim_next_candidate!
    assert_equal op.id, claimed_op.id
    assert_equal 1, captured_gen

    # Concurrent webhook arrives and commits state update, incrementing generation
    op.with_lock do
      op.reload
      op.observation_generation = 2
      op.status = "processed"
      op.save!
    end

    # Worker finishes GET with older status and attempts convergence with captured_gen = 1
    stale_payload = { "id" => op.gateway_refund_id, "status" => "pending" }
    result = RefundReconciliationService.converge_state!(
      claimed_op, claim_token, captured_gen, stale_payload, "pending"
    )

    assert_equal :stale_observation_discarded, result
    op.reload
    assert_equal "processed", op.status, "Processed webhook status must be preserved"
    assert_nil op.claim_token, "Lease must be cleared on discard"
  end

  # Scenario 8: Uniqueness collision persistence across outer transaction
  test "Safe creation records ReconciliationAnomaly upon RecordNotUnique collision" do
    colliding_id = "rfnd_collision_test_#{SecureRandom.hex(4)}"

    # Operation 1 claims the ID
    op_primary = @payment.refund_operations.create!(
      amount: BigDecimal("100.00"),
      currency: "INR",
      status: "processed",
      idempotency_key: "idemp_coll_1_#{SecureRandom.hex(4)}",
      gateway_refund_id: colliding_id
    )

    # Operation 2 attempts to ingest with same gateway ID on another payment
    other_payment = Payment.create!(
      order: @order,
      amount: BigDecimal("500.00"),
      currency: "INR",
      status: "completed",
      provider: "razorpay",
      gateway_payment_id: "pay_other_#{SecureRandom.hex(4)}"
    )

    payload = {
      "id" => colliding_id,
      "payment_id" => other_payment.gateway_payment_id,
      "amount" => 10000,
      "currency" => "INR",
      "status" => "processed",
    }

    assert_difference("ReconciliationAnomaly.count", 1) do
      PaymentRefundAuditService.ingest_external_refund!(other_payment, payload)
    end

    anomaly = ReconciliationAnomaly.find_by(gateway_refund_id: colliding_id)
    assert anomaly.present?
    assert_equal op_primary.id, anomaly.existing_refund_operation_id
    assert_equal "unique_gateway_refund_id_collision", anomaly.anomaly_type
  end

  test "converge_state! catches collision at post-rollback boundary and quarantines operation" do
    colliding_id = "rfnd_converge_coll_#{SecureRandom.hex(4)}"

    # Operation 1 already claimed colliding_id
    op_primary = @payment.refund_operations.create!(
      amount: BigDecimal("100.00"),
      currency: "INR",
      status: "processed",
      idempotency_key: "idemp_conv_1_#{SecureRandom.hex(4)}",
      gateway_refund_id: colliding_id,
    )

    # Operation 2 was submitted without gateway_refund_id initially
    op_secondary = @payment.refund_operations.create!(
      amount: BigDecimal("150.00"),
      currency: "INR",
      status: "submitted",
      idempotency_key: "idemp_conv_2_#{SecureRandom.hex(4)}",
      observation_generation: 1,
    )

    claimed_op, claim_token, captured_gen = RefundReconciliationService.claim_next_candidate!
    assert_equal op_secondary.id, claimed_op.id

    gateway_resp = { "id" => colliding_id, "amount" => 15000, "status" => "processed" }

    assert_difference("ReconciliationAnomaly.count", 1) do
      outcome = RefundReconciliationService.converge_state!(
        claimed_op, claim_token, captured_gen, gateway_resp, "processed"
      )
      assert_equal :collision_quarantined, outcome
    end

    anomaly = ReconciliationAnomaly.find_by(gateway_refund_id: colliding_id)
    assert anomaly.present?
    assert_equal op_primary.id, anomaly.existing_refund_operation_id
    assert_equal op_secondary.id, anomaly.conflicting_refund_operation_id
    assert_equal "unique_gateway_refund_id_collision", anomaly.anomaly_type

    op_secondary.reload
    assert_equal "reconciliation_needed", op_secondary.status
    assert op_secondary.requires_manual_review?
    assert_includes op_secondary.manual_review_reason, "Duplicate gateway refund ID collision"
  end

  test "Safe creation handles raw ActiveRecord::RecordNotUnique database race without aborting outer transaction" do
    colliding_id = "rfnd_db_unique_#{SecureRandom.hex(4)}"

    op_primary = @payment.refund_operations.create!(
      amount: BigDecimal("100.00"),
      currency: "INR",
      status: "processed",
      idempotency_key: "idemp_db_1_#{SecureRandom.hex(4)}",
      gateway_refund_id: colliding_id
    )

    other_payment = Payment.create!(
      order: @order,
      amount: BigDecimal("500.00"),
      currency: "INR",
      status: "completed",
      provider: "razorpay",
      gateway_payment_id: "pay_db_other_#{SecureRandom.hex(4)}"
    )

    payload = {
      "id" => colliding_id,
      "payment_id" => other_payment.gateway_payment_id,
      "amount" => 10000,
      "currency" => "INR",
      "status" => "processed",
    }

    # Simulate database-level unique index race condition
    other_payment.refund_operations.stub(:create!, ->(*_args, **_kw) {
      raise ActiveRecord::RecordNotUnique.new("PG::UniqueViolation: duplicate key value violates unique constraint")
    }) do
      assert_difference("ReconciliationAnomaly.count", 1) do
        PaymentRefundAuditService.ingest_external_refund!(other_payment, payload)
      end
    end

    anomaly = ReconciliationAnomaly.find_by(gateway_refund_id: colliding_id)
    assert anomaly.present?
    assert_equal op_primary.id, anomaly.existing_refund_operation_id
    assert_equal "unique_gateway_refund_id_collision", anomaly.anomaly_type
  end

  # Payload validation
  test "validate_and_sanitize_gateway_refund_payload! rejects invalid IDs and amounts" do
    # Invalid ID
    assert_raises(PaymentRefundAuditService::MalformedGatewayPayloadError) do
      PaymentRefundAuditService.validate_and_sanitize_gateway_refund_payload!(
        @payment,
        { "id" => "invalid_id", "amount" => 1000, "currency" => "INR" }
      )
    end

    # Negative amount
    assert_raises(PaymentRefundAuditService::MalformedGatewayPayloadError) do
      PaymentRefundAuditService.validate_and_sanitize_gateway_refund_payload!(
        @payment,
        { "id" => "rfnd_12345", "amount" => -500, "currency" => "INR" }
      )
    end

    # Payment ID mismatch
    assert_raises(PaymentRefundAuditService::MalformedGatewayPayloadError) do
      PaymentRefundAuditService.validate_and_sanitize_gateway_refund_payload!(
        @payment,
        { "id" => "rfnd_12345", "payment_id" => "pay_wrong", "amount" => 1000, "currency" => "INR" }
      )
    end
  end
end
