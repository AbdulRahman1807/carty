# app/jobs/refund_reconciliation_job.rb
# frozen_string_literal: true

class RefundReconciliationJob < ApplicationJob
  queue_as :default

  STALE_ESCALATION_WINDOW = 14.days

  def perform(refund_operation_id = nil)
    if refund_operation_id.present?
      op = RefundOperation.find_by(id: refund_operation_id)
      return unless op

      RefundReconciliationService.reconcile_single_operation!(op)
      return { reconciled: 1, single_operation_id: op.id }
    end

    # 1. Recover orphaned or expired claims where worker died
    # rubocop:disable Rails/SkipsModelValidations
    recovered_count = RefundOperation.where(claim_expires_at: ..Time.current)
      .where.not(claim_token: nil)
      .update_all(claim_token: nil, claim_expires_at: nil, next_reconciliation_at: Time.current)
    # rubocop:enable Rails/SkipsModelValidations

    if recovered_count > 0
      Rails.logger.info("[RefundReconciliationJob] Recovered #{recovered_count} expired refund leases")
    end

    # 2. Reconcile claimable pending operations
    reconciled_count = RefundReconciliationService.reconcile_pending_operations!(limit: 50)

    # 3. Escalate stale pending refunds (> 14 days) to manual review
    # rubocop:disable Rails/SkipsModelValidations
    escalated_count = RefundOperation.where(status: %w[submitted reconciliation_needed rate_limited])
      .where(created_at: ..STALE_ESCALATION_WINDOW.ago)
      .where(requires_manual_review: false)
      .update_all(
        requires_manual_review: true,
        manual_review_reason: "Refund operation pending > 14 days without terminal gateway resolution."
      )
    # rubocop:enable Rails/SkipsModelValidations

    if escalated_count > 0
      Rails.logger.warn("[RefundReconciliationJob] Escalated #{escalated_count} stale refunds (> 14 days) to manual review")
    end

    { reconciled: reconciled_count, recovered: recovered_count, escalated: escalated_count }
  end
end
