# frozen_string_literal: true

# One block of the storefront homepage, below the hero banners. The team arranges them in
# Admin › Online store; a store that hasn't yet gets DEFAULTS.
class HomepageSection < ApplicationRecord
  KINDS = {
    "collection" => "Products from a collection",
    "new_arrivals" => "New arrivals",
    "categories" => "Shop by category",
    "features" => "Store highlights",
    "promo" => "Promotion",
  }.freeze

  FEATURE_ICONS = %w[truck shield rotate headset sparkles badge gift leaf].freeze
  PRODUCT_LIMITS = (4..12)
  MAX_FEATURES = 4

  DEFAULTS = [
    { kind: "categories", title: "Shop by category" },
    { kind: "new_arrivals", title: "New arrivals", settings: { "limit" => 8 } },
  ].freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: false

  normalizes :title, :subtitle, with: ->(text) { text.to_s.squish.presence }

  validates :kind, inclusion: { in: KINDS.keys }
  validates :title, length: { maximum: 80 }
  validates :subtitle, length: { maximum: 200 }
  validate :settings_match_kind

  scope :ordered, -> { order(:position, :id) }
  scope :visible, -> { where(is_active: true) }

  # The sections the homepage shows: the store's own, or the defaults if it has none yet.
  def self.for_store(org_id)
    saved = where(org_id: org_id).ordered.to_a
    saved.presence || DEFAULTS.each_with_index.map { |attrs, index| new(attrs.merge(org_id: org_id, position: index)) }
  end

  def product_limit
    settings["limit"].to_i.clamp(PRODUCT_LIMITS.min, PRODUCT_LIMITS.max)
  end

  private

  def settings_match_kind
    self.settings = {} unless settings.is_a?(Hash)
    case kind
    when "collection"
      errors.add(:settings, "need a collection") unless Collection.exists?(org_id: org_id, id: settings["collection_id"])
      validate_limit
    when "new_arrivals"
      validate_limit
    when "features"
      validate_features
    when "promo"
      errors.add(:title, "is required for a promotion") if title.blank?
      errors.add(:settings, "need a link for the button") if settings["button_label"].present? && settings["link_url"].blank?
      if settings["link_url"].present? && !StorefrontLinkValidator.valid_link?(settings["link_url"])
        errors.add(:settings, "have a button link that isn't a store path or https:// address")
      end
      errors.add(:settings, "have a button label over 30 characters") if settings["button_label"].to_s.length > 30
    end
  end

  def validate_limit
    return if settings["limit"].blank? || PRODUCT_LIMITS.cover?(settings["limit"].to_i)

    errors.add(:settings, "can show #{PRODUCT_LIMITS.min} to #{PRODUCT_LIMITS.max} products")
  end

  def validate_features
    items = settings["items"]
    unless items.is_a?(Array) && items.size.between?(1, MAX_FEATURES)
      return errors.add(:settings, "need 1 to #{MAX_FEATURES} highlights")
    end

    items.each do |item|
      next if item.is_a?(Hash) && item["title"].to_s.strip.present? && item["title"].to_s.length <= 40 &&
              item["text"].to_s.length <= 80 && FEATURE_ICONS.include?(item["icon"].to_s)

      errors.add(:settings, "have a highlight without a title (40 characters max), with text over 80 characters or an unknown icon")
      break
    end
  end
end
