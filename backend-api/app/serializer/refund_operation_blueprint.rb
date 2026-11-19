# app/serializer/refund_operation_blueprint.rb
# frozen_string_literal: true

class RefundOperationBlueprint < Blueprinter::Base
  identifier :id

  fields :payment_id, :amount, :currency, :status, :gateway_refund_id,
         :reason, :idempotency_key, :financial_discrepancy, :discrepancy_amount,
         :requires_manual_review, :manual_review_reason, :last_gateway_status,
         :last_gateway_observed_at, :reconciliation_attempts_count,
         :next_reconciliation_at, :created_at, :updated_at, :refund_method, :external_reference

  field :order_id do |refund_op|
    refund_op.payment&.order_id
  end

  field :order_number do |refund_op|
    refund_op.payment&.order&.order_number
  end
end
