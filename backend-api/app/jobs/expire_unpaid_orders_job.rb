# app/jobs/expire_unpaid_orders_job.rb
class ExpireUnpaidOrdersJob < ApplicationJob
  queue_as :default

  DEFAULT_BATCH_SIZE = 100

  # Scheduled worker to expire abandoned unpaid orders and release inventory
  def perform(batch_size = DEFAULT_BATCH_SIZE)
    processed_count = 0
    expired_count = 0
    errors_count = 0

    # Bounded query: Find pending, unpaid orders whose expires_at timestamp has passed
    # and whose inventory has not yet been released.
    candidates = Order.where(status: "pending", payment_status: "unpaid")
                      .where("expires_at < ?", Time.current)
                      .where(inventory_released: false)
                      .order(:expires_at)
                      .limit(batch_size)

    candidates.find_each do |order|
      processed_count += 1
      begin
        # Lock candidate order using the strict global lock hierarchy (Order first)
        order.with_lock do
          # Recheck current state and expiration time under the exclusive lock
          next unless order.status == "pending" && order.payment_status == "unpaid"
          next unless order.expires_at.present? && Time.current > order.expires_at
          next if order.inventory_released?

          # Release inventory back to product variants atomically and idempotently
          order.release_inventory!
          order.update!(status: "cancelled")
          expired_count += 1
          Rails.logger.info("[ExpireUnpaidOrdersJob] Expired Order ##{order.id} (#{order.order_number}) and released inventory.")
        end
      rescue StandardError => e
        errors_count += 1
        Rails.logger.error("[ExpireUnpaidOrdersJob] Failed to expire Order ##{order.id}: #{e.message}")
        # One malformed or locked order does not prevent the batch from continuing
      end
    end

    {
      processed: processed_count,
      expired: expired_count,
      errors: errors_count
    }
  end
end
