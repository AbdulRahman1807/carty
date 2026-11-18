# app/models/order_return.rb
# frozen_string_literal: true

class OrderReturn < ApplicationRecord
  belongs_to :order
  belongs_to :organization, foreign_key: :org_id
  belongs_to :user
  belongs_to :actioned_by, class_name: "User", optional: true
  belongs_to :received_by, class_name: "User", optional: true

  has_many :order_return_items, dependent: :destroy

  STATUSES = %w[requested approved rejected received completed cancelled].freeze
  RETURN_WINDOW = 14.days

  validates :status, inclusion: { in: STATUSES }
  validates :reason, presence: true, length: { maximum: 200 }
  validates :customer_note, length: { maximum: 1000 }
  validates :refund_amount, numericality: { greater_than_or_equal_to: 0 }

  scope :requested, -> { where(status: "requested") }
  scope :approved, -> { where(status: "approved") }
  scope :rejected, -> { where(status: "rejected") }
  scope :completed, -> { where(status: "completed") }
  scope :recent_first, -> { order(created_at: :desc) }

  def requested?
    status == "requested"
  end

  def approved?
    status == "approved"
  end

  def rejected?
    status == "rejected"
  end

  def completed?
    status == "completed"
  end

  def eligible_for_decision?
    requested?
  end

  def eligible_for_receipt?
    approved?
  end
end
