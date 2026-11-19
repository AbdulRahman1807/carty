# app/services/review_eligibility_service.rb
# frozen_string_literal: true

class ReviewEligibilityService
  QUALIFYING_ORDER_STATUSES = %w[confirmed shipped delivered].freeze
  QUALIFYING_PAYMENT_STATUS = "paid"

  # Determines if the customer has an authoritative, completed, and paid purchase
  # of the specified product in the matching organization.
  def self.verified_purchase?(user:, product:)
    return false unless user.present? && product.present?
    return false if user.respond_to?(:guest?) && user.guest?

    Order.joins(:order_items)
         .exists?(user_id: user.id,
                  org_id: product.org_id,
                  payment_status: QUALIFYING_PAYMENT_STATUS,
                  status: QUALIFYING_ORDER_STATUSES,
                  order_items: { product_id: product.id })
  end
end
