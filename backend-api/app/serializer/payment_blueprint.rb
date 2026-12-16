# app/serializer/payment_blueprint.rb
# frozen_string_literal: true

class PaymentBlueprint < Blueprinter::Base
  identifier :id

  fields :order_id, :amount, :currency, :status, :provider, :gateway_payment_id,
         :payment_reference, :total_refunded_amount, :financial_discrepancy,
         :requires_manual_review, :duplicate_of_payment_id, :last_refund_audited_at, :created_at, :updated_at

  field :gateway_order_id do |payment|
    payment.payment_reference
  end

  view :admin do
    association :refund_operations, blueprint: RefundOperationBlueprint
  end
end
