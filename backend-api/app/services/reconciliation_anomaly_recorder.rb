# frozen_string_literal: true

# Records a reconciliation anomaly (e.g. Razorpay reports a refund id already recorded against
# another payment) and makes sure someone hears about it: it is reported to error tracking, the
# store team gets the payment-review email for the order it concerns, and it stays on the admin
# "Needs attention" list (Admin::ReconciliationAnomaliesController) until the owner resolves it.
class ReconciliationAnomalyRecorder
  # What is reported to error tracking for each anomaly recorded.
  class AnomalyRecorded < StandardError; end

  # Durably records an anomaly in a clean transaction/savepoint on the current connection.
  # Avoids thread-versus-held-lock deadlocks by executing within the caller's connection context.
  def self.record!(gateway_refund_id:, anomaly_type:, reason: nil, details: {}, existing_op_id: nil, conflicting_op_id: nil, existing_pay_id: nil, conflicting_pay_id: nil)
    anomaly = ReconciliationAnomaly.transaction(requires_new: true) do
      ReconciliationAnomaly.create!(
        gateway_refund_id: gateway_refund_id,
        anomaly_type: anomaly_type,
        reason: reason,
        details: details,
        existing_refund_operation_id: existing_op_id,
        existing_payment_id: existing_pay_id,
        conflicting_refund_operation_id: conflicting_op_id,
        conflicting_payment_id: conflicting_pay_id
      )
    end
    alert(anomaly)
    anomaly
  rescue StandardError => e
    Rails.logger.error("[ReconciliationAnomalyRecorder] CRITICAL: Failed to persist anomaly: #{e.message}")
    Rails.error.report(e, handled: true, context: { gateway_refund_id: gateway_refund_id, anomaly_type: anomaly_type })
    nil
  end

  # The email goes out once the caller's transaction commits (Notifications.deliver_later); one
  # per anomaly, even several on one order. An anomaly with no payment linked has no store to
  # email: error tracking is then the only alert.
  def self.alert(anomaly)
    Rails.error.report(
      AnomalyRecorded.new("#{anomaly.anomaly_type}: #{anomaly.reason}"), handled: true, severity: :error,
      context: { reconciliation_anomaly_id: anomaly.id, gateway_refund_id: anomaly.gateway_refund_id }
    )
    order = (anomaly.conflicting_payment || anomaly.existing_payment)&.order
    if order
      Notifications.deliver_later("staff_payment_review", order, reason: "reconciliation_anomaly", anomaly_id: anomaly.id)
    end
  end
  private_class_method :alert
end
