# app/models/refund_operation.rb
class RefundOperation < ApplicationRecord
  belongs_to :payment
  belongs_to :requested_by, class_name: "User", optional: true

  STATUSES = %w[requested submitted processed failed reconciliation_needed].freeze

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :idempotency_key, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }

  scope :processed, -> { where(status: "processed") }
  scope :pending_review, -> { where(status: %w[submitted reconciliation_needed]) }

  def requested?
    status == "requested"
  end

  def submitted?
    status == "submitted"
  end

  def processed?
    status == "processed"
  end

  def failed?
    status == "failed"
  end

  def reconciliation_needed?
    status == "reconciliation_needed"
  end

  def mark_submitted!
    update!(status: "submitted")
  end

  def mark_processed!(gateway_id, gateway_data = {})
    data = gateway_data.is_a?(Hash) ? gateway_data.deep_dup : gateway_data
    payment&.scrub_pii_hash!(data) if payment&.order&.user&.deleted? && data.is_a?(Hash)
    update!(
      status: "processed",
      gateway_refund_id: gateway_id,
      gateway_response: data
    )
  end

  def mark_failed!(error_message, gateway_data = {})
    # State machine rule: An already processed refund must never be reversed by a delayed failure event
    return false if processed?

    data = gateway_data.is_a?(Hash) ? gateway_data.deep_dup : gateway_data
    payment&.scrub_pii_hash!(data) if payment&.order&.user&.deleted? && data.is_a?(Hash)

    sanitized_error = error_message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED]")
    update!(
      status: "failed",
      last_error: sanitized_error,
      gateway_response: data
    )
  end

  def mark_reconciliation_needed!(error_message)
    sanitized_error = error_message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED]")
    update!(
      status: "reconciliation_needed",
      last_error: sanitized_error
    )
  end
end
