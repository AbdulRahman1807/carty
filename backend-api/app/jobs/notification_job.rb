# frozen_string_literal: true

# Delivers one transactional email from Notifications::Catalog, at most once per type and record.
#
# Enqueue through Notifications.deliver_later. A failed send is recorded on its
# NotificationDelivery (not left as a failed job as well): RecoverStalledNotificationsJob retries
# failed and stalled deliveries up to NotificationDelivery::MAX_ATTEMPTS, and FailedJobsCheckJob
# reports the ones that gave up.
class NotificationJob < ApplicationJob
  queue_as :default

  # Addresses left behind by account deletion (User#anonymize!); never emailed.
  ANONYMISED_ADDRESSES = /@anonymized\.local\z|\Aanonymized@deleted\.local\z/

  # dedupe_key: which occurrence of a repeatable email this is (Notifications::Catalog); jobs
  # enqueued before it existed run with "".
  def perform(notification_type, record_type, record_id, params = {}, dedupe_key = "")
    entry = Notifications::Catalog.fetch(notification_type)
    return log("unknown record type #{record_type} for #{notification_type}") unless record_type == entry.record_class

    record = entry.record_class.constantize.find_by(id: record_id)
    return log("#{record_type}##{record_id} no longer exists; #{notification_type} skipped") unless record

    params = params.to_h.stringify_keys
    recipients = deliverable_recipients(entry, record)
    return log("no recipient for #{notification_type} on #{record_type}##{record_id}; skipped") if recipients.empty?

    delivery = NotificationDelivery.claim(notification_type: entry.type, record: record, recipient: recipients.join(", "), dedupe_key: dedupe_key)
    return log("#{notification_type} for #{record_type}##{record_id} already sent or in progress; skipped") unless delivery

    params = remember_params(delivery, params)

    begin
      mail = entry.build.call(record, params.merge("recipients" => recipients))
      mail.deliver_now
      delivery.mark_delivered!
      Rails.logger.info("[NotificationJob] Delivered #{notification_type} for #{record_type}##{record_id}")
    rescue StandardError => e
      delivery.mark_failed!(e.message)
      Rails.logger.error("[NotificationJob] Failed delivering #{notification_type} for #{record_type}##{record_id}: #{e.message}")
    end
  end

  private

  def deliverable_recipients(entry, record)
    if entry.customer? && customer_deleted?(record)
      log("customer account deleted; #{entry.type} on #{record.class.name}##{record.id} skipped")
      return []
    end

    Array(entry.recipients.call(record)).filter_map { |address| address.to_s.strip.presence }
                                        .reject { |address| address.match?(ANONYMISED_ADDRESSES) }
                                        .uniq
  end

  # The first attempt stores its parameters on the delivery; a retry enqueued without them
  # (RecoverStalledNotificationsJob, or an older job) reuses what was stored.
  def remember_params(delivery, params)
    stored = delivery.metadata.is_a?(Hash) ? delivery.metadata["params"] : nil
    return stored if params.empty? && stored.is_a?(Hash)

    delivery.update!(metadata: (delivery.metadata || {}).merge("params" => params)) if params.any?
    params
  end

  def customer_deleted?(record)
    order = case record
    when Order then record
    when Payment, OrderReturn then record.order
    when RefundOperation then record.payment&.order
    end
    order&.user&.deleted? || false
  end

  def log(message)
    Rails.logger.info("[NotificationJob] #{message}")
    nil
  end
end
