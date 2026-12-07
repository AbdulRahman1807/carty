# frozen_string_literal: true

# Emails customers whose sold-out size is back, once each. Runs every few minutes and looks at every
# open alert rather than reacting to stock changes, so every way stock can come back (a restock, a
# cancelled order, a size switched on again, an import) is covered without a hook on each.
# An alert is closed as its email is queued; NotificationDelivery retries a send that fails.
class StockAlertJob < ApplicationJob
  queue_as :default

  MAX_PER_RUN = 500

  def perform
    sent = 0
    StockAlert.ready.includes(:user, :product, :product_variant).limit(MAX_PER_RUN).each do |alert|
      next if alert.product.organization&.draft?

      alert.update!(notified_at: Time.current)
      Notifications.deliver_later("back_in_stock", alert)
      sent += 1
    end
    Rails.logger.info("[StockAlertJob] Told #{sent} #{'customer'.pluralize(sent)} a size is back")
  end
end
