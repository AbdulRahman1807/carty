# frozen_string_literal: true

# A hero banner at the top of the homepage: an image with an optional heading, text and button,
# shown in position order while it is live (Schedulable). Several live banners rotate.
class Banner < ApplicationRecord
  include Schedulable

  belongs_to :organization, foreign_key: :org_id, inverse_of: false
  # Wide image for tablets and desktops; an optional portrait one for phones.
  has_one_attached :image
  has_one_attached :mobile_image

  normalizes :title, :subtitle, :button_label, :link_url, with: ->(text) { text.to_s.squish.presence }

  validates :title, presence: true, length: { maximum: 80 }
  validates :subtitle, length: { maximum: 160 }
  validates :button_label, length: { maximum: 30 }
  validates :link_url, storefront_link: true, allow_blank: true
  validate :button_needs_link
  validate :image_attached

  scope :ordered, -> { order(:position, :id) }

  private

  def button_needs_link
    errors.add(:link_url, "is needed for the button") if button_label.present? && link_url.blank?
  end

  def image_attached
    errors.add(:image, "is required") unless image.attached?
  end
end
