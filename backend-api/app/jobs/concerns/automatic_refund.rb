# frozen_string_literal: true

# What a job that refunds automatically (a cancellation or a return) does with the answer.
#
# - Database hiccups (deadlock, lock timeout, lost connection) are retried: the refund is
#   idempotent by its key, so running again is safe.
# - Razorpay turned the refund down (it is failed): the store team is emailed.
# - The refund was refused before it started (no refund operation, e.g. a payment with a refund
#   discrepancy): it is reported to error tracking; the discrepancy already emailed the team.
# - Rate limited or awaiting reconciliation: RefundReconciliationService sends it again or settles
#   it, and emails the team if it stays unresolved.
module AutomaticRefund
  extend ActiveSupport::Concern

  included do
    retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, ActiveRecord::ConnectionNotEstablished,
             wait: :polynomially_longer, attempts: 5
  end

  private

  def handle_refund_outcome(result, payment:, idempotency_key:)
    return if result.nil? || result[:success]

    refund_op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
    if refund_op.nil?
      Rails.error.report(RefundService::AutomaticRefundRefused.new(result[:error]), handled: true,
                                                                                   context: { payment_id: payment.id, idempotency_key: idempotency_key })
    elsif refund_op.failed?
      Notifications.deliver_later("staff_refund_attention", refund_op)
    end
  end
end
