# app/models/refund_operation.rb
class RefundOperation < ApplicationRecord
  belongs_to :payment
  belongs_to :requested_by, class_name: "User", optional: true
  has_one :credit_note, dependent: :restrict_with_exception
  has_many :reconciliation_anomalies, foreign_key: :existing_refund_operation_id, dependent: :restrict_with_exception, inverse_of: :existing_refund_operation

  STATUSES = %w[requested submitted processed failed reconciliation_needed rate_limited].freeze

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :idempotency_key, presence: true, uniqueness: true
  validates :gateway_refund_id, uniqueness: true, allow_nil: true
  validates :status, inclusion: { in: STATUSES }
  validates :observation_generation, numericality: { greater_than_or_equal_to: 0 }
  validates :reconciliation_attempts_count, numericality: { greater_than_or_equal_to: 0 }
  validate :cannot_transition_from_processed, on: :update

  scope :processed, -> { where(status: "processed") }
  scope :pending_review, -> { where(status: %w[submitted reconciliation_needed rate_limited]) }
  scope :claimable_for_reconciliation, -> {
    where(status: %w[submitted reconciliation_needed rate_limited])
      .where("claim_expires_at IS NULL OR claim_expires_at <= ?", Time.current)
      .where("next_reconciliation_at IS NULL OR next_reconciliation_at <= ?", Time.current)
  }
  scope :requiring_manual_review, -> { where(requires_manual_review: true) }
  scope :with_financial_discrepancy, -> { where(financial_discrepancy: true) }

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

  def rate_limited?
    status == "rate_limited"
  end

  def mark_submitted!
    return false if processed?
    update!(status: "submitted")
  end

  def mark_rate_limited!(error_message)
    return false if processed?
    sanitized_error = error_message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED]")
    update!(
      status: "rate_limited",
      last_error: sanitized_error
    )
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
    return false if processed?

    sanitized_error = error_message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED]")
    update!(
      status: "reconciliation_needed",
      last_error: sanitized_error
    )
  end

  private

  def cannot_transition_from_processed
    if status_was == "processed" && status != "processed"
      errors.add(:status, "cannot transition away from processed")
    end
  end
end
