# test/jobs/refund_jobs_test.rb
# frozen_string_literal: true

require "test_helper"

class RefundJobsTest < ActiveJob::TestCase
  setup do
    @org = Organization.create!(name: "Job Store", slug: "job-store-#{SecureRandom.hex(4)}", is_active: true)
    @customer = User.create!(
      email_address: "cust_job_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :customer,
      organization: @org,
      name: "Job Customer"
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
      gateway_payment_id: "pay_test_jobs_#{SecureRandom.hex(4)}"
    )
  end

  test "RefundReconciliationJob recovers expired claims and escalates stale refunds" do
    # 1. Expired claim
    op_expired = @payment.refund_operations.create!(
      amount: BigDecimal("100.00"),
      currency: "INR",
      status: "submitted",
      idempotency_key: "idemp_job_exp_#{SecureRandom.hex(4)}",
      claim_token: "expired_token",
      claim_started_at: 10.minutes.ago,
      claim_expires_at: 2.minutes.ago
    )

    # 2. Stale refund (> 14 days old)
    op_stale = @payment.refund_operations.create!(
      amount: BigDecimal("200.00"),
      currency: "INR",
      status: "submitted",
      idempotency_key: "idemp_job_stale_#{SecureRandom.hex(4)}",
      created_at: 15.days.ago
    )

    result = RefundReconciliationJob.new.perform
    assert result[:recovered] >= 1
    assert result[:escalated] >= 1

    op_expired.reload
    assert_nil op_expired.claim_token
    assert_nil op_expired.claim_expires_at

    op_stale.reload
    assert op_stale.requires_manual_review?
    assert_includes op_stale.manual_review_reason, "14 days"
  end

  test "RefundReconciliationJob can perform single-operation reconciliation" do
    op = @payment.refund_operations.create!(
      amount: BigDecimal("150.00"),
      currency: "INR",
      status: "reconciliation_needed",
      gateway_refund_id: "rfnd_job_single_#{SecureRandom.hex(4)}",
      idempotency_key: "idemp_job_single_#{SecureRandom.hex(4)}"
    )

    result = RefundReconciliationJob.new.perform(op.id)
    assert_equal 1, result[:reconciled]
    assert_equal op.id, result[:single_operation_id]
  end

  # The audit job's own rules (F45): one sweep at a time across processes, the tiers in priority
  # order, and it stops when the hour's Razorpay budget is spent. The audit itself is stubbed.
  def audited_by_job(budget: Float::INFINITY)
    audited = []
    complete = RazorpayGateway::PaginationResult.new(items: [], complete: true)
    remaining = budget
    AuditRateLimiter.stub(:has_budget?, -> { (remaining -= 1) >= 0 }) do
      PaymentRefundAuditService.stub(:audit_payment!, ->(payment:) { audited << payment.id; complete }) do
        PaymentRefundAuditJob.new.perform
      end
    end
    audited
  end

  def tier_payments
    aged = Payment.create!(order: @order, amount: 500, currency: "INR", status: "completed", provider: "razorpay", gateway_payment_id: "pay_aged_#{SecureRandom.hex(4)}")
    aged.refund_operations.create!(amount: 100, currency: "INR", status: "submitted", idempotency_key: "idem_aged_#{SecureRandom.hex(4)}")
    aged.update_columns(created_at: 200.days.ago)
    settled = Payment.create!(order: @order, amount: 300, currency: "INR", status: "refunded", provider: "razorpay", gateway_payment_id: "pay_settled_#{SecureRandom.hex(4)}")
    settled.update_columns(updated_at: 8.days.ago)
    { aged: aged.id, active: @payment.id, settled: settled.id }
  end

  test "PaymentRefundAuditJob audits aged unresolved payments first, then active ones, then settled ones" do
    tiers = tier_payments

    assert_equal tiers.values, audited_by_job & tiers.values
    assert_not_nil Payment.find(tiers[:settled]).last_refund_audited_at
  end

  test "PaymentRefundAuditJob stops when the audit budget runs out" do
    tiers = tier_payments

    assert_equal [tiers[:aged]], audited_by_job(budget: 1)
    assert_nil @payment.reload.last_refund_audited_at, "the next tier waits for the next run"
  end

  test "PaymentRefundAuditJob does nothing while another process holds the audit lock" do
    tier_payments
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    other = PG.connect(host: config[:host], port: config[:port], dbname: config[:database], user: config[:username], password: config[:password])
    other.exec("SELECT pg_advisory_lock(#{PaymentRefundAuditJob::AUDIT_ADVISORY_LOCK_ID})")

    assert_empty audited_by_job
  ensure
    other&.close
  end
end
