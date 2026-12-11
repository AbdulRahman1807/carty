# app/models/notification_delivery.rb
class NotificationDelivery < ApplicationRecord
  belongs_to :record, polymorphic: true

  MAX_ATTEMPTS = 3
  STALLED_TIMEOUT = 5.minutes

  STATUSES = %w[pending sending delivered failed].freeze

  include AASM
  include StatusLifecycle

  # An email's delivery (AASM on status; change it through these events, see StatusLifecycle):
  # claimed for sending (also to retry a failure, or to take over a stalled send), delivered or
  # failed, and put back to pending when a worker died mid-send (RecoverStalledNotificationsJob).
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :pending, initial: true
    state :sending, :delivered, :failed

    event :start_sending do
      transitions from: %i[pending sending failed], to: :sending
    end

    event :deliver do
      transitions from: :sending, to: :delivered
    end

    event :fail do
      transitions from: %i[pending sending], to: :failed
    end

    event :requeue do
      transitions from: :sending, to: :pending
    end
  end

  validates :notification_type, presence: true
  validates :recipient, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :attempts_count, numericality: { greater_than_or_equal_to: 0 }

  scope :delivered, -> { where(status: "delivered") }
  scope :pending, -> { where(status: "pending") }
  scope :sending, -> { where(status: "sending") }
  scope :failed, -> { where(status: "failed") }

  scope :stalled, -> {
    where(status: "sending")
      .where(last_attempted_at: ...STALLED_TIMEOUT.ago)
  }

  scope :retryable_failures, -> {
    where(status: "failed")
      .where(attempts_count: ...MAX_ATTEMPTS)
      .where(last_attempted_at: ...5.minutes.ago)
  }

  def self.already_delivered?(notification_type, record, dedupe_key: "")
    exists?(notification_type: notification_type.to_s, record: record, dedupe_key: dedupe_key.to_s, status: "delivered")
  end

  # Claims the delivery record for sending with concurrency lock, status tracking, and retry tracking.
  # Returns the locked NotificationDelivery instance if claiming was successful, or nil if already delivered or actively sending.
  # dedupe_key: which occurrence of a repeatable email this is (Notifications::Catalog), "" for the rest.
  def self.claim_for_sending(notification_type:, record:, recipient:, dedupe_key: "")
    transaction do
      delivery = find_or_initialize_by(
        notification_type: notification_type.to_s,
        record_type: record.class.name,
        record_id: record.id,
        dedupe_key: dedupe_key.to_s
      )

      # Acquire row lock if record already exists
      delivery.lock! if delivery.persisted?

      if delivery.status == "delivered"
        Rails.logger.info("[NotificationDelivery] Notification #{notification_type} already delivered for #{record.class.name}##{record.id}")
        return nil
      end

      # Concurrency guard: If actively sending and attempt was made recently, another worker owns it
      if delivery.status == "sending" && delivery.last_attempted_at.present? && delivery.last_attempted_at > STALLED_TIMEOUT.ago
        Rails.logger.info("[NotificationDelivery] Notification #{notification_type} is actively being sent by another worker for #{record.class.name}##{record.id}")
        return nil
      end

      # Max attempts exceeded
      if delivery.attempts_count >= MAX_ATTEMPTS && delivery.status == "failed"
        Rails.logger.warn("[NotificationDelivery] Notification #{notification_type} reached max attempts (#{MAX_ATTEMPTS}) for #{record.class.name}##{record.id}")
        return nil
      end

      delivery.recipient = recipient
      delivery.start_sending # saved below
      delivery.attempts_count += 1
      delivery.last_attempted_at = Time.current
      delivery.save!

      delivery
    end
  rescue ActiveRecord::RecordNotUnique
    # Handle race on initial insert
    claim_for_sending(notification_type: notification_type, record: record, recipient: recipient, dedupe_key: dedupe_key)
  end

  # Compatibility alias
  def self.claim(notification_type:, record:, recipient:, dedupe_key: "")
    claim_for_sending(notification_type: notification_type, record: record, recipient: recipient, dedupe_key: dedupe_key)
  end

  def mark_delivered!
    assign_attributes(delivered_at: Time.current, last_error: nil)
    deliver!
  end

  def mark_failed!(error_message)
    sanitized_error = error_message.to_s.gsub(/key_[a-zA-Z0-9]+/, "[FILTERED]")
    assign_attributes(last_error: sanitized_error, metadata: (metadata || {}).merge("last_failed_at" => Time.current.iso8601))
    fail!
  end
end
