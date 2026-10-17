# app/jobs/recover_stalled_notifications_job.rb
class RecoverStalledNotificationsJob < ApplicationJob
  queue_as :default

  DEFAULT_BATCH_SIZE = 50

  # Periodic worker to identify notifications that were abandoned during a worker crash
  # (stuck in 'sending') or failed due to transient network/SMTP errors and need retry.
  def perform(batch_size = DEFAULT_BATCH_SIZE)
    stalled_count = 0
    retried_count = 0

    # 1. Recover stalled deliveries (worker died while 'sending' > 5 mins ago)
    stalled_deliveries = NotificationDelivery.stalled.limit(batch_size)
    stalled_deliveries.find_each do |delivery|
      begin
        delivery.with_lock do
          next unless delivery.sending? && delivery.last_attempted_at < NotificationDelivery::STALLED_TIMEOUT.ago
          Rails.logger.warn("[RecoverStalledNotificationsJob] Recovering abandoned notification ##{delivery.id} (#{delivery.notification_type} on #{delivery.record_type}##{delivery.record_id})")
          # Reset to pending or immediately re-enqueue
          delivery.update!(status: "pending")
          CustomerNotificationJob.perform_later(
            delivery.notification_type,
            delivery.record_type,
            delivery.record_id
          )
          stalled_count += 1
        end
      rescue StandardError => e
        Rails.logger.error("[RecoverStalledNotificationsJob] Failed recovering stalled delivery ##{delivery.id}: #{e.message}")
      end
    end

    # 2. Retry transient failures that haven't exhausted attempts
    failed_deliveries = NotificationDelivery.retryable_failures.limit(batch_size)
    failed_deliveries.find_each do |delivery|
      begin
        delivery.with_lock do
          next unless delivery.failed? && delivery.attempts_count < NotificationDelivery::MAX_ATTEMPTS
          Rails.logger.info("[RecoverStalledNotificationsJob] Retrying failed notification ##{delivery.id} (#{delivery.notification_type} on #{delivery.record_type}##{delivery.record_id})")
          CustomerNotificationJob.perform_later(
            delivery.notification_type,
            delivery.record_type,
            delivery.record_id
          )
          retried_count += 1
        end
      rescue StandardError => e
        Rails.logger.error("[RecoverStalledNotificationsJob] Failed retrying delivery ##{delivery.id}: #{e.message}")
      end
    end

    {
      recovered_stalled: stalled_count,
      retried_failed: retried_count
    }
  end
end
