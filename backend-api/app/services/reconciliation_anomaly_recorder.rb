# app/services/reconciliation_anomaly_recorder.rb
# frozen_string_literal: true

class ReconciliationAnomalyRecorder
  # Durably records an anomaly in a clean transaction/savepoint on the current connection.
  # Avoids thread-versus-held-lock deadlocks by executing within the caller's connection context.
  def self.record!(gateway_refund_id:, anomaly_type:, reason: nil, details: {}, existing_op_id: nil, conflicting_op_id: nil, existing_pay_id: nil, conflicting_pay_id: nil)
    ReconciliationAnomaly.transaction(requires_new: true) do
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
  rescue StandardError => e
    Rails.logger.error("[ReconciliationAnomalyRecorder] CRITICAL: Failed to persist anomaly: #{e.message}")
    Rails.error.report(e, handled: true, context: { gateway_refund_id: gateway_refund_id, anomaly_type: anomaly_type })
    nil
  end
end
