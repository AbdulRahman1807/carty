# app/jobs/expire_unpaid_orders_job.rb
class ExpireUnpaidOrdersJob < ApplicationJob
  queue_as :default

  DEFAULT_BATCH_SIZE = 100
  MAX_BATCH_SIZE = 1000

  # Scheduled worker to expire abandoned unpaid orders and release inventory
  def perform(batch_size = DEFAULT_BATCH_SIZE)
    processed_count = 0
    expired_count = 0
    errors_count = 0

    # Defensively normalize batch_size to a bounded positive integer [1..MAX_BATCH_SIZE]
    parsed_batch = batch_size.to_s.to_i
    effective_batch_size = if parsed_batch > 0
                             [parsed_batch, MAX_BATCH_SIZE].min
                           else
                             DEFAULT_BATCH_SIZE
                           end

    # Bounded query: Find pending, unpaid orders whose expires_at timestamp has passed
    # and whose inventory has not yet been released.
    # Order strictly by expires_at ASC so the oldest expired orders are reclaimed first.
    # Use .each instead of .find_each so that the ORDER BY and LIMIT are strictly enforced
    # without ActiveRecord ignoring the custom order or raising batch warnings.
    candidates = Order.where(status: "pending", payment_status: "unpaid")
                      .where("expires_at < ?", Time.current)
                      .where(inventory_released: false)
                      .order(:expires_at)
                      .limit(effective_batch_size)

    candidates.each do |order|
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
