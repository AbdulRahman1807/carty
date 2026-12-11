# app/models/order_fulfillment_event.rb
# frozen_string_literal: true

class OrderFulfillmentEvent < ApplicationRecord
  belongs_to :order
  belongs_to :organization, foreign_key: :org_id, inverse_of: false
  belongs_to :user, optional: true # Actor (admin, customer, or nil for system/gateway event)

  EVENT_TYPES = %w[
    status_change
    processing
    shipped
    delivered
    returned_to_origin
    payment_collected
    cancelled
    return_requested
    return_approved
    return_rejected
    returned
    refund_initiated
    refund_completed
    note_added
    payment_review_resolved
  ].freeze

  validates :event_type, presence: true, inclusion: { in: EVENT_TYPES }
  validates :to_status, presence: true

  scope :chronological, -> { order(created_at: :asc) }
  scope :recent_first, -> { order(created_at: :desc) }
end
