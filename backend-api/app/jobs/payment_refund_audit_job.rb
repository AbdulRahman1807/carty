# app/jobs/payment_refund_audit_job.rb
# frozen_string_literal: true

class PaymentRefundAuditJob < ApplicationJob
  queue_as :default

  limits_concurrency to: 1, key: -> { "payment_refund_audit_job" }
  AUDIT_ADVISORY_LOCK_ID = 918_273_645

  def perform
    got_lock = ActiveRecord::Base.connection.select_value(
      "SELECT pg_try_advisory_lock(#{AUDIT_ADVISORY_LOCK_ID})"
    )
    return unless got_lock

    begin
      execute_tiered_audit_sweep
    ensure
      ActiveRecord::Base.connection.execute(
        "SELECT pg_advisory_unlock(#{AUDIT_ADVISORY_LOCK_ID})"
      )
    end
  end

  private

  def execute_tiered_audit_sweep
    # Priority Tier 1: Aged payments with unresolved operations (Highest Operational Priority)
    exhausted = process_candidate_scope(
      Payment.aged_with_unresolved_operations
             .order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, payments.id ASC"))
             .limit(10)
    )
    return if exhausted

    # Priority Tier 2: Active & partially refunded payments (High Volatility)
    exhausted = process_candidate_scope(
      Payment.eligible_for_active_refund_audit
             .order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, id ASC"))
             .limit(20)
    )
    return if exhausted

    # Priority Tier 3: Fully refunded payments (Verification & Archival)
    process_candidate_scope(
      Payment.eligible_for_settled_refund_audit
             .order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, id ASC"))
             .limit(10)
    )

    monitor_backlog_telemetry
  end

  def process_candidate_scope(scope)
    scope.each do |payment|
      return true unless AuditRateLimiter.has_budget?

      result = PaymentRefundAuditService.audit_payment!(payment: payment)

      # rubocop:disable Rails/SkipsModelValidations
      if result.complete?
        payment.update_columns(last_refund_audited_at: Time.current)
      elsif result.failure_reason == :budget_exhausted
        payment.update_columns(last_refund_audited_at: 20.hours.ago)
        return true
      else
        payment.update_columns(last_refund_audited_at: 20.hours.ago)
      end
      # rubocop:enable Rails/SkipsModelValidations
    rescue StandardError => e
      Rails.logger.error("[PaymentRefundAuditJob] Failed payment ##{payment.id}: #{e.message}")
      Rails.error.report(e, handled: true, context: { payment_id: payment.id })
    end
    false
  end

  def monitor_backlog_telemetry
    backlog_count = Payment.eligible_for_active_refund_audit
      .where("last_refund_audited_at IS NULL OR last_refund_audited_at < ?", 48.hours.ago)
      .count

    if backlog_count > 240
      Rails.logger.warn("[PaymentRefundAuditJob] AUDIT BACKLOG ALERT: #{backlog_count} payments exceed 48h audit latency")
    end
  end
end
