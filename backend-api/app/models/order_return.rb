# app/models/order_return.rb
# frozen_string_literal: true

class OrderReturn < ApplicationRecord
  belongs_to :order
  belongs_to :organization, foreign_key: :org_id, inverse_of: false
  belongs_to :user
  belongs_to :actioned_by, class_name: "User", optional: true
  belongs_to :received_by, class_name: "User", optional: true

  has_many :order_return_items, dependent: :destroy
  has_many :refund_operations, dependent: :restrict_with_exception

  STATUSES = %w[requested approved rejected completed].freeze
  RETURN_WINDOW = 14.days

  include AASM
  include StatusLifecycle

  # A return's lifecycle (AASM on status; change it through these events, see StatusLifecycle):
  # the customer requests it, the team approves or rejects it, and an approved return is
  # completed when the items arrive (restocked and refunded in one step, OrderReturnService).
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :requested, initial: true
    state :approved, :rejected, :completed

    event :approve do
      transitions from: :requested, to: :approved
    end

    event :reject do
      transitions from: :requested, to: :rejected
    end

    event :complete do
      transitions from: :approved, to: :completed
    end
  end

  validates :status, inclusion: { in: STATUSES }
  validates :reason, presence: true, length: { maximum: 200 }
  validates :customer_note, length: { maximum: 1000 }
  validates :refund_amount, numericality: { greater_than_or_equal_to: 0 }

  scope :requested, -> { where(status: "requested") }
  scope :approved, -> { where(status: "approved") }
  scope :rejected, -> { where(status: "rejected") }
  scope :completed, -> { where(status: "completed") }
  scope :recent_first, -> { order(created_at: :desc) }

  def eligible_for_decision?
    may_approve?
  end

  def eligible_for_receipt?
    may_complete?
  end

  # Removes what the customer (or the team, about them) typed. The amounts and dates stay, as
  # the financial record.
  def anonymize_customer_pii!
    order_return_items.update_all(reason: nil) # rubocop:disable Rails/SkipsModelValidations -- clearing free text
    update_columns(reason: "Return requested by customer", customer_note: nil, admin_notes: "[REDACTED]", updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations -- anonymising return records
  end
end
