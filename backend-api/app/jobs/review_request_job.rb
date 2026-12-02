# frozen_string_literal: true

# Asks customers to review what they were delivered: one email per order, a week after delivery.
#
# Runs hourly and looks at every order delivered between DELAY and MAX_AGE ago that hasn't been asked
# yet (NotificationDelivery's once-per-order guarantee is the final say), rather than scheduling a
# job at delivery, so a restart, a changed setting or a late deploy loses nothing. Everyone who
# qualifies is asked, whatever they paid or how the order went: never only the happy ones.
#
# An order is asked when it
# - is delivered and still delivered (a return in progress or completed is left out),
# - belongs to a published store that hasn't switched review requests off, and
# - has at least one product the customer can still review (ReviewEligibilityService).
#
# Switching the setting on, or deploying this, asks the orders delivered in that window all at once;
# MAX_PER_RUN spreads a large backlog over a few hours.
class ReviewRequestJob < ApplicationJob
  queue_as :default

  DELAY = 7.days
  MAX_AGE = 30.days
  MAX_PER_RUN = 200

  def perform
    asked = 0
    candidates.find_each do |order|
      break if asked >= MAX_PER_RUN
      next unless askable?(order)

      Notifications.deliver_later("review_request", order)
      asked += 1
    end
    Rails.logger.info("[ReviewRequestJob] Asked #{asked} #{'customer'.pluralize(asked)} for a review")
  end

  private

  def candidates
    already_asked = NotificationDelivery.where(notification_type: "review_request", record_type: "Order").select(:record_id)
    Order.joins(:organization).includes(:organization)
         .where(status: "delivered", delivered_at: MAX_AGE.ago..DELAY.ago)
         .where(organizations: { status: "published" })
         .where("organizations.business_settings->>'review_requests_enabled' IS DISTINCT FROM 'false'")
         .where.not(id: already_asked)
         .includes(:user, order_items: :product)
  end

  # The query above only narrows the list; the store's own answer (and everything else) is decided here.
  def askable?(order)
    order.organization.review_requests_enabled? && reachable?(order) && order.order_items.filter_map(&:product).uniq.any? do |product|
      ReviewEligibilityService.check_order(order: order, product: product).allowed?
    end
  end

  # A real address: an order with none falls back to the shared guest account's placeholder.
  def reachable?(order)
    email = order.customer_email.to_s
    email.present? && !email.start_with?(User::GUEST_CHECKOUT_EMAIL_PREFIX)
  end
end
