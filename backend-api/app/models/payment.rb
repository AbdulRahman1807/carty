class Payment < ApplicationRecord
  belongs_to :order
  has_many :payment_events, dependent: :nullify
  has_many :refund_operations, dependent: :destroy

  STATUSES = %w[pending completed failed refunded].freeze
  PROVIDERS = %w[razorpay cod].freeze

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :status, inclusion: { in: STATUSES }

  scope :pending, -> { where(status: "pending") }
  scope :completed, -> { where(status: "completed") }
  scope :failed, -> { where(status: "failed") }

  def pending?
    status == "pending"
  end

  def completed?
    status == "completed"
  end

  def failed?
    status == "failed"
  end

  def mark_completed!(gateway_data = {})
    pay_id = gateway_data[:gateway_payment_id] || gateway_data["gateway_payment_id"] || gateway_data["id"] || gateway_payment_id
    update!(
      status: "completed",
      gateway_payment_id: pay_id,
      gateway_response: gateway_response.to_h.merge(gateway_data)
    )
  end

  def mark_failed!(reason = nil, gateway_data = {})
    # State machine rule: An already completed payment must never be downgraded by a delayed failure event
    return false if completed?

    pay_id = gateway_data[:gateway_payment_id] || gateway_data["gateway_payment_id"] || gateway_data["id"] || gateway_payment_id
    update!(
      status: "failed",
      gateway_payment_id: pay_id,
      gateway_response: gateway_response.to_h.merge(gateway_data).merge("failure_reason" => reason)
    )
  end
end
