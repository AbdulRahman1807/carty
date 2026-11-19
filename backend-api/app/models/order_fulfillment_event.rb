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

  # Customer-safe display message representing this lifecycle milestone
  def customer_description
    case event_type
    when "status_change", "processing"
      case to_status
      when "pending" then "Order placed"
      when "confirmed" then order.cash_on_delivery? ? "Order confirmed: pay in cash on delivery" : "Payment confirmed and order placed"
      when "processing" then "Order is being packed and prepared for dispatch"
      when "shipped"
        carrier_info = metadata["carrier_name"].presence || order.carrier_name
        trk = metadata["tracking_number"].presence || order.tracking_number
        if carrier_info.present? && trk.present?
          "Shipped via #{carrier_info} (Tracking: #{trk})"
        else
          "Order shipped"
        end
      when "delivered" then "Package delivered"
      when "cancelled" then "Order cancelled"
      when "return_requested" then "Return request submitted"
      when "return_approved" then "Return request approved"
      when "return_rejected" then "Return request declined"
      when "returned" then "Returned items received"
      else "Order status updated to #{to_status.humanize}"
      end
    when "shipped"
      carrier_info = metadata["carrier_name"].presence || order.carrier_name
      trk = metadata["tracking_number"].presence || order.tracking_number
      if carrier_info.present? && trk.present?
        "Shipped via #{carrier_info} (Tracking: #{trk})"
      else
        "Order shipped"
      end
    when "delivered"
      "Package delivered"
    when "returned_to_origin"
      "The courier couldn't deliver the package and returned it to us"
    when "payment_collected"
      "Cash payment of #{Inr.format(BigDecimal(metadata['amount'].to_s))} received on delivery"
    when "cancelled"
      "Order cancelled"
    when "return_requested"
      "Return request submitted"
    when "return_approved"
      "Return request approved"
    when "return_rejected"
      "Return request declined"
    when "returned"
      "Returned items received"
    when "refund_initiated"
      "Refund of ₹#{metadata['amount']} initiated"
    when "refund_completed"
      "Refund of ₹#{metadata['amount']} completed successfully"
    else
      "Order update: #{to_status.humanize}"
    end
  end
end
