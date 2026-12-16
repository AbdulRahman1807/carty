# app/models/refund_operation.rb
class RefundOperation < ApplicationRecord
  belongs_to :payment
  belongs_to :requested_by, class_name: "User", optional: true
  # The return this refund is for, if any (its credit note then reverses the returned lines).
  belongs_to :order_return, optional: true
  has_one :credit_note, dependent: :restrict_with_exception
  has_many :reconciliation_anomalies, foreign_key: :existing_refund_operation_id, dependent: :restrict_with_exception, inverse_of: :existing_refund_operation

  STATUSES = %w[requested submitted processed failed reconciliation_needed rate_limited].freeze
  # How the money went back: through Razorpay, or, for an order paid in cash on delivery, paid
  # by the store itself and recorded with its reference (RefundService.record_manual_refund).
  REFUND_METHODS = %w[razorpay upi bank_transfer cash].freeze
  MANUAL_REFUND_METHODS = (REFUND_METHODS - ["razorpay"]).freeze
  # Every status before the refund is settled: each records what Razorpay last reported, and a
  # later observation (a webhook, the reconciliation poller, the refund audit) may move it on.
  UNSETTLED = %i[requested submitted rate_limited reconciliation_needed failed].freeze

  # The longest reference (a UPI or bank transaction id) recorded for a refund paid by hand.
  EXTERNAL_REFERENCE_MAX_LENGTH = 100

  # What a caller's idempotency key may look like: it is sent to Razorpay and stored, so it is
  # bounded and plain.
  IDEMPOTENCY_KEY_FORMAT = /\A[a-zA-Z0-9_\-.:]{10,128}\z/

  include AASM
  include StatusLifecycle

  # A refund's lifecycle (AASM on status; change it through these events, see StatusLifecycle).
  # "processed" is final: money that reached the customer is never un-refunded. Until then the
  # status follows the gateway: submitted (in flight), rate limited (retry later), needs
  # reconciliation (ambiguous, a person or the poller must check), failed (Razorpay said so;
  # a later observation may still find it processed).
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :requested, initial: true
    state :submitted, :rate_limited, :reconciliation_needed, :failed, :processed

    event :submit do
      transitions from: %i[requested submitted rate_limited reconciliation_needed], to: :submitted
    end

    event :rate_limit do
      transitions from: %i[requested submitted rate_limited reconciliation_needed], to: :rate_limited
    end

    event :require_reconciliation do
      transitions from: UNSETTLED, to: :reconciliation_needed
    end

    event :fail do
      transitions from: UNSETTLED, to: :failed
    end

    event :settle do
      transitions from: UNSETTLED, to: :processed
    end
  end

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :idempotency_key, presence: true, uniqueness: true
  validates :gateway_refund_id, uniqueness: true, allow_nil: true
  validates :status, inclusion: { in: STATUSES }
  validates :refund_method, inclusion: { in: REFUND_METHODS }
  validates :external_reference, length: { maximum: EXTERNAL_REFERENCE_MAX_LENGTH }
  validates :observation_generation, numericality: { greater_than_or_equal_to: 0 }
  validates :reconciliation_attempts_count, numericality: { greater_than_or_equal_to: 0 }

  scope :processed, -> { where(status: "processed") }
  scope :pending_review, -> { where(status: %w[submitted reconciliation_needed rate_limited]) }
  scope :claimable_for_reconciliation, -> {
    where(status: %w[submitted reconciliation_needed rate_limited])
      .where("claim_expires_at IS NULL OR claim_expires_at <= ?", Time.current)
      .where("next_reconciliation_at IS NULL OR next_reconciliation_at <= ?", Time.current)
  }
  scope :requiring_manual_review, -> { where(requires_manual_review: true) }
  scope :with_financial_discrepancy, -> { where(financial_discrepancy: true) }

  def self.valid_idempotency_key?(key)
    key.is_a?(String) && key.match?(IDEMPOTENCY_KEY_FORMAT)
  end

  def manual?
    refund_method != "razorpay"
  end

  # The gateway reported on this refund. Counted, so the reconciler can tell whether anything
  # new arrived while it was looking.
  def record_gateway_observation!(gateway_status)
    self.observation_generation += 1
    self.last_gateway_observed_at = Time.current
    self.last_gateway_status = gateway_status
    save! if changed?
  end

  def mark_submitted!
    return false unless may_submit?

    submit!
  end

  # Razorpay turned the request away unread (HTTP 429), so the refund never started.
  # RefundReconciliationService sends it again with the same key once the wait is over; the wait
  # doubles with each attempt, from 2 minutes up to about an hour.
  def mark_rate_limited!(error_message)
    return false unless may_rate_limit?

    self.last_error = sanitize_gateway_error(error_message)
    self.next_reconciliation_at = (2.minutes * (2**[reconciliation_attempts_count, 5].min)).from_now
    rate_limit!
  end

  def mark_processed!(gateway_id, gateway_data = {})
    data = gateway_data.is_a?(Hash) ? gateway_data.deep_dup : gateway_data
    payment&.scrub_pii_hash!(data) if payment&.order&.user&.deleted? && data.is_a?(Hash)
    assign_attributes(gateway_refund_id: gateway_id, gateway_response: data)
    settle!
  end

  def mark_failed!(error_message, gateway_data = {})
    # A delayed failure never reverses a processed refund.
    return false unless may_fail?

    data = gateway_data.is_a?(Hash) ? gateway_data.deep_dup : gateway_data
    payment&.scrub_pii_hash!(data) if payment&.order&.user&.deleted? && data.is_a?(Hash)
    assign_attributes(last_error: sanitize_gateway_error(error_message), gateway_response: data)
    fail!
  end

  def mark_reconciliation_needed!(error_message)
    return false unless may_require_reconciliation?

    self.last_error = sanitize_gateway_error(error_message)
    require_reconciliation!
  end

  private

  # Gateway messages can echo key ids; they never reach the database.
  def sanitize_gateway_error(message)
    message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED]")
  end
end
