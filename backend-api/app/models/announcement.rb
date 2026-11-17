# frozen_string_literal: true

# The one-line message in the bar above the store header ("Free shipping over ₹999"), with an
# optional link. When several are live at once, a scheduled one (a sale with a start or end
# time) wins over an always-on one, and then the one that started most recently.
class Announcement < ApplicationRecord
  include Schedulable

  belongs_to :organization, foreign_key: :org_id, inverse_of: false

  normalizes :message, :link_label, :link_url, with: ->(text) { text.to_s.squish.presence }

  validates :message, presence: true, length: { maximum: 160 }
  validates :link_label, length: { maximum: 30 }
  validates :link_url, storefront_link: true, allow_blank: true
  validate :label_needs_link

  # The announcement to show now, if any.
  def self.current(org_id, at = Time.current)
    live(at).where(org_id: org_id)
            .order(Arel.sql("(starts_at IS NULL AND ends_at IS NULL) ASC, COALESCE(starts_at, created_at) DESC"), id: :desc)
            .first
  end

  private

  def label_needs_link
    errors.add(:link_url, "is needed for the link text") if link_label.present? && link_url.blank?
  end
end
