# frozen_string_literal: true

# Content that shows only between optional start and end times (banners, announcements).
# Times are stored in UTC; the admin enters them in the store's local time.
module Schedulable
  extend ActiveSupport::Concern

  included do
    scope :live, ->(at = Time.current) {
      where(is_active: true)
        .where("#{table_name}.starts_at IS NULL OR #{table_name}.starts_at <= ?", at)
        .where("#{table_name}.ends_at IS NULL OR #{table_name}.ends_at > ?", at)
    }

    validate :ends_after_start
  end

  # "off" (switched off), "scheduled" (starts later), "live" or "ended".
  def schedule_status(at = Time.current)
    return "off" unless is_active
    return "scheduled" if starts_at && starts_at > at
    return "ended" if ends_at && ends_at <= at

    "live"
  end

  private

  def ends_after_start
    return unless starts_at && ends_at && ends_at <= starts_at

    errors.add(:ends_at, "must be after the start time")
  end
end
