# app/jobs/customer_notification_job.rb
class CustomerNotificationJob < ApplicationJob
  queue_as :default

  # Dispatches transactional emails asynchronously and idempotently.
  # Duplicate jobs for the same notification_type and record are safely deduplicated.
  def perform(notification_type, record_type, record_id, extra_params = {})
    klass = record_type.to_s.safe_constantize
    return unless klass

    record = klass.find_by(id: record_id)
    return unless record

    recipient = determine_recipient(notification_type, record)
    if recipient.blank? || recipient.end_with?("@anonymized.local") || recipient == "anonymized@deleted.local"
      Rails.logger.info("[CustomerNotificationJob] Skipped notification for deleted/anonymized recipient on #{record_type}##{record_id}")
      return
    end

    if (record.respond_to?(:user) && record.user&.deleted?) || (record.respond_to?(:order) && record.order&.user&.deleted?)
      Rails.logger.info("[CustomerNotificationJob] Skipped notification for deleted user account on #{record_type}##{record_id}")
      return
    end

    # Atomic claim: Database uniqueness constraint guarantees only one delivery per record
    delivery = NotificationDelivery.claim(
      notification_type: notification_type,
      record: record,
      recipient: recipient
    )

    unless delivery
      Rails.logger.info("[CustomerNotificationJob] Skipped duplicate notification: #{notification_type} for #{record_type}##{record_id}")
      return
    end

    begin
      mail = build_mail(notification_type, record, extra_params)
      if mail
        mail.deliver_now
        delivery.mark_delivered!
        Rails.logger.info("[CustomerNotificationJob] Delivered #{notification_type} email to #{recipient} for #{record_type}##{record_id}")
      else
        delivery.destroy
      end
    rescue StandardError => e
      delivery.mark_failed!(e.message)
      Rails.logger.error("[CustomerNotificationJob] Failed delivering #{notification_type} to #{recipient}: #{e.message}")
      raise e
    end
  end

  private

  def determine_recipient(type, record)
    case type.to_s
    when "order_confirmation", "payment_requires_review"
      record.customer_email
    when "payment_failed"
      record.order&.customer_email
    when "refund_processed"
      record.payment&.order&.customer_email
    end
  end

  def build_mail(type, record, extra_params)
    case type.to_s
    when "order_confirmation"
      CustomerMailer.order_confirmation(record)
    when "payment_failed"
      CustomerMailer.payment_failed(record.order, record)
    when "payment_requires_review"
      payment_id = extra_params["payment_id"] || extra_params[:payment_id]
      payment = Payment.find_by(id: payment_id) || record.payments.last
      CustomerMailer.payment_requires_review(record, payment)
    when "refund_processed"
      payment = record.payment
      order = payment&.order
      CustomerMailer.refund_processed(order, payment, record)
    end
  end
end
