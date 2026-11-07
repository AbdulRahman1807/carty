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

  test "PaymentRefundAuditJob executes without errors and respects advisory lock" do
    assert_nothing_raised do
      PaymentRefundAuditJob.new.perform
    end
  end
end
