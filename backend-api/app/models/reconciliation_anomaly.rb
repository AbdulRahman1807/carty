# app/models/reconciliation_anomaly.rb
# frozen_string_literal: true

class ReconciliationAnomaly < ApplicationRecord
  belongs_to :existing_refund_operation, class_name: "RefundOperation", optional: true
  belongs_to :existing_payment, class_name: "Payment", optional: true
  belongs_to :conflicting_refund_operation, class_name: "RefundOperation", optional: true
  belongs_to :conflicting_payment, class_name: "Payment", optional: true

  has_many :reconciliation_anomaly_resolutions, dependent: :restrict_with_exception

  validates :gateway_refund_id, presence: true
  validates :anomaly_type, presence: true

  attr_readonly :gateway_refund_id, :anomaly_type, :reason, :details,
                :existing_refund_operation_id, :existing_payment_id,
                :conflicting_refund_operation_id, :conflicting_payment_id,
                :created_at

  def readonly?
    !new_record?
  end

  before_update  { throw :abort }
  before_destroy { throw :abort }
end
