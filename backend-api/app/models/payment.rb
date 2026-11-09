class Payment < ApplicationRecord
  belongs_to :order
  # Set when this is a second successful payment for an order that was already paid.
  belongs_to :duplicate_of_payment, class_name: "Payment", optional: true
  has_many :duplicate_payments, class_name: "Payment", foreign_key: :duplicate_of_payment_id, dependent: :nullify, inverse_of: :duplicate_of_payment
  has_many :payment_events, dependent: :nullify
  has_many :refund_operations, dependent: :destroy
  has_many :reconciliation_anomalies, foreign_key: :existing_payment_id, dependent: :restrict_with_exception, inverse_of: :existing_payment

  LOOKBACK_WINDOW = 180.days

  delegate :org_id, :organization, to: :order, allow_nil: true

  STATUSES = %w[pending completed failed refunded partially_refunded].freeze
  PROVIDERS = %w[razorpay cod].freeze

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :status, inclusion: { in: STATUSES }

  scope :pending, -> { where(status: "pending") }
  scope :completed, -> { where(status: "completed") }
  scope :failed, -> { where(status: "failed") }
  scope :refunded, -> { where(status: %w[refunded partially_refunded]) }

  # Batch 2B Audit Scopes:
  scope :eligible_for_active_refund_audit, -> {
    where(status: %w[completed partially_refunded])
      .where(financial_discrepancy: false)
      .where(requires_manual_review: false)
      .where(created_at: LOOKBACK_WINDOW.ago..)
      .where("last_refund_audited_at IS NULL OR last_refund_audited_at <= ?", 24.hours.ago)
  }

  scope :eligible_for_settled_refund_audit, -> {
    where(status: "refunded")
      .where(financial_discrepancy: false)
      .where(requires_manual_review: false)
      .where(created_at: LOOKBACK_WINDOW.ago..)
      .where(
        "(updated_at <= :seven_days_ago AND (last_refund_audited_at IS NULL OR last_refund_audited_at <= updated_at)) OR " \
        "(last_refund_audited_at <= :ninety_days_ago)",
        seven_days_ago: 7.days.ago,
        ninety_days_ago: 90.days.ago
      )
  }

  scope :duplicates, -> { where.not(duplicate_of_payment_id: nil) }

  def duplicate?
    duplicate_of_payment_id.present?
  end

  scope :requiring_operator_review, -> {
    where("financial_discrepancy = TRUE OR requires_manual_review = TRUE")
  }

  scope :aged_with_unresolved_operations, -> {
    where(payments: { created_at: ...LOOKBACK_WINDOW.ago })
      .joins(:refund_operations)
      .where(refund_operations: { status: %w[submitted reconciliation_needed] })
      .where("payments.last_refund_audited_at IS NULL OR payments.last_refund_audited_at <= ?", 7.days.ago)
      .distinct
  }

  def pending?
    status == "pending"
  end

  def completed?
    status == "completed"
  end

  def failed?
    status == "failed"
  end

  def refunded?
    status == "refunded"
  end

  def partially_refunded?
    status == "partially_refunded"
  end

  def total_refunded_amount
    refund_operations.processed.sum(:amount)
  end

  def total_reserved_refund_amount
    refund_operations.where(status: %w[requested submitted reconciliation_needed rate_limited]).sum(:amount)
  end

  def remaining_refundable_amount
    [amount - (total_refunded_amount + total_reserved_refund_amount), BigDecimal("0.0")].max
  end

  def mark_completed!(gateway_data = {})
    pay_id = gateway_data[:gateway_payment_id] || gateway_data["gateway_payment_id"] || gateway_data["id"] || gateway_payment_id
    new_response = gateway_response.to_h.merge(gateway_data)
    scrub_pii_hash!(new_response) if order&.user&.deleted?
    update!(
      status: "completed",
      gateway_payment_id: pay_id,
      gateway_response: new_response
    )
  end

  def mark_failed!(reason = nil, gateway_data = {})
    # State machine rule: An already completed or refunded payment must never be downgraded by a delayed failure event
    return false if completed? || refunded? || partially_refunded?

    pay_id = gateway_data[:gateway_payment_id] || gateway_data["gateway_payment_id"] || gateway_data["id"] || gateway_payment_id
    new_response = gateway_response.to_h.merge(gateway_data).merge("failure_reason" => reason)
    scrub_pii_hash!(new_response) if order&.user&.deleted?
    update!(
      status: "failed",
      gateway_payment_id: pay_id,
      gateway_response: new_response
    )
  end

  # rubocop:disable Rails/SkipsModelValidations
  def anonymize_customer_pii!
    if gateway_response.is_a?(Hash) && gateway_response.present?
      scrubbed = gateway_response.deep_dup
      scrub_pii_hash!(scrubbed)
      update_columns(gateway_response: scrubbed)
    end

    payment_events.find_each do |event|
      if event.payload.is_a?(Hash) && event.payload.present?
        event_scrubbed = event.payload.deep_dup
        scrub_pii_hash!(event_scrubbed)
        event.update_columns(payload: event_scrubbed)
      end
    end

    refund_operations.find_each do |refund_op|
      if refund_op.gateway_response.is_a?(Hash) && refund_op.gateway_response.present?
        refund_scrubbed = refund_op.gateway_response.deep_dup
        scrub_pii_hash!(refund_scrubbed)
        refund_op.update_columns(gateway_response: refund_scrubbed)
      end
    end
  end
  # rubocop:enable Rails/SkipsModelValidations

  def scrub_pii_hash!(hash)
    pii_keys = %w[email contact phone customer_name customer_email customer_phone cardholder_name vpa notes billing_address shipping_address]
    hash.each do |k, v|
      key_str = k.to_s.downcase
      if pii_keys.include?(key_str) || (key_str == "name" && (hash.key?("network") || hash.key?("last4") || hash.key?("card")))
        hash[k] = "[REDACTED]"
      elsif v.is_a?(Hash)
        scrub_pii_hash!(v)
      elsif v.is_a?(Array)
        v.each { |item| scrub_pii_hash!(item) if item.is_a?(Hash) }
      end
    end
  end
end
