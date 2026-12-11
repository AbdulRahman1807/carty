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
          if delivery.attempts_count >= NotificationDelivery::MAX_ATTEMPTS
            Rails.logger.warn("[RecoverStalledNotificationsJob] Abandoned notification ##{delivery.id} exceeded max attempts (#{NotificationDelivery::MAX_ATTEMPTS}); marking failed.")
            delivery.mark_failed!("Abandoned worker execution exceeded max attempts (#{NotificationDelivery::MAX_ATTEMPTS})")
          else
            Rails.logger.warn("[RecoverStalledNotificationsJob] Recovering abandoned notification ##{delivery.id} (#{delivery.notification_type} on #{delivery.record_type}##{delivery.record_id})")
            delivery.last_attempted_at = Time.current
            delivery.requeue!
            redispatch(delivery)
            stalled_count += 1
          end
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
          delivery.update!(last_attempted_at: Time.current)
          redispatch(delivery)
          retried_count += 1
        end
      rescue StandardError => e
        Rails.logger.error("[RecoverStalledNotificationsJob] Failed retrying delivery ##{delivery.id}: #{e.message}")
      end
    end

    # 3. Recover pending outbox records that were persisted in a business transaction but never dispatched
    # (e.g. process crashed or terminated after database commit before asynchronous job enqueue)
    pending_count = 0
    pending_deliveries = NotificationDelivery.pending
      .where(created_at: ...1.minute.ago)
      .where("last_attempted_at IS NULL OR last_attempted_at < ?", NotificationDelivery::STALLED_TIMEOUT.ago)
      .limit(batch_size)

    pending_deliveries.find_each do |delivery|
      begin
        delivery.with_lock do
          next unless delivery.pending? && delivery.created_at < 1.minute.ago
          Rails.logger.info("[RecoverStalledNotificationsJob] Recovering unqueued pending outbox delivery ##{delivery.id} (#{delivery.notification_type} on #{delivery.record_type}##{delivery.record_id})")
          delivery.update!(last_attempted_at: Time.current)
          redispatch(delivery)
          pending_count += 1
        end
      rescue StandardError => e
        Rails.logger.error("[RecoverStalledNotificationsJob] Failed recovering pending delivery ##{delivery.id}: #{e.message}")
      end
    end

    {
      recovered_stalled: stalled_count,
      retried_failed: retried_count,
      recovered_pending: pending_count,
    }
  end

  private

  # Re-enqueues a delivery with the parameters it was first sent with (stored by NotificationJob),
  # so a retried email says the same thing as the original attempt would have.
  def redispatch(delivery)
    params = delivery.metadata.is_a?(Hash) ? delivery.metadata.fetch("params", {}) : {}
    NotificationJob.perform_later(delivery.notification_type, delivery.record_type, delivery.record_id, params, delivery.dedupe_key)
  end
end
