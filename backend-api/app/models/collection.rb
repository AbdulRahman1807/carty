# frozen_string_literal: true

# A group of products shown on its own page (/collections/:slug) and on the homepage.
# Manual collections list hand-picked products in the team's order; automatic ones include every
# active product matching their rules (CollectionProductsQuery), so they stay up to date.
class Collection < ApplicationRecord
  KINDS = %w[manual automatic].freeze

  SORT_ORDERS = {
    "manual" => "Hand-picked order",
    "newest" => "Newest first",
    "best_selling" => "Best selling (last 90 days)",
    "price_asc" => "Price, low to high",
    "price_desc" => "Price, high to low",
    "name_asc" => "Name, A to Z",
  }.freeze

  # Rules of an automatic collection; a product must match all that are set.
  RULE_KEYS = %w[category_ids min_price max_price attribute_key attribute_value added_within_days in_stock_only].freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: :collections
  has_many :collection_products, -> { order(:position, :id) }, dependent: :delete_all, inverse_of: :collection
  has_one_attached :image

  normalizes :name, with: ->(name) { name.to_s.squish }
  normalizes :description, with: ->(text) { text.to_s.strip.presence }

  before_validation :assign_slug, if: -> { slug.blank? && name.present? }
  before_validation :normalize_rules

  validates :name, presence: true, length: { maximum: 80 }
  validates :description, length: { maximum: 1000 }
  validates :slug, presence: true, length: { maximum: 80 },
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: "can only contain lowercase letters, numbers and dashes" },
                   uniqueness: { scope: :org_id }
  validates :kind, inclusion: { in: KINDS }
  validates :sort_order, inclusion: { in: SORT_ORDERS.keys }
  validate :sort_order_matches_kind
  validate :rules_are_valid, if: :automatic?

  scope :active, -> { where(is_active: true) }

  def manual?
    kind == "manual"
  end

  def automatic?
    kind == "automatic"
  end

  # The active products in this collection, in its sort order.
  def products_scope
    CollectionProductsQuery.new(self).call
  end

  # Replaces a manual collection's products with these ids, in this order. Ids from another
  # store, unknown ids and duplicates are ignored.
  def replace_products!(product_ids)
    ids = Array(product_ids).map(&:to_i).select(&:positive?).uniq
    valid = Product.where(org_id: org_id, id: ids).pluck(:id).to_set
    transaction do
      collection_products.delete_all
      ids.select { |id| valid.include?(id) }.each_with_index do |id, index|
        collection_products.create!(product_id: id, position: index)
      end
    end
  end

  private

  def assign_slug
    base = name.parameterize.first(70).presence || "collection"
    candidate = base
    suffix = 2
    while Collection.where(org_id: org_id, slug: candidate).where.not(id: id).exists?
      candidate = "#{base}-#{suffix}"
      suffix += 1
    end
    self.slug = candidate
  end

  # Keeps known rules only, with consistent types, and drops empty ones.
  def normalize_rules
    raw = rules.is_a?(Hash) ? rules.stringify_keys.slice(*RULE_KEYS) : {}
    raw["category_ids"] = Array(raw["category_ids"]).map(&:to_i).select(&:positive?).uniq if raw.key?("category_ids")
    raw["added_within_days"] = raw["added_within_days"].to_i if raw["added_within_days"].present?
    raw["in_stock_only"] = ActiveModel::Type::Boolean.new.cast(raw["in_stock_only"]) if raw.key?("in_stock_only")
    %w[min_price max_price attribute_key attribute_value].each { |key| raw[key] = raw[key].to_s.strip if raw.key?(key) }
    self.rules = raw.compact_blank
  end

  def sort_order_matches_kind
    errors.add(:sort_order, "can't be the hand-picked order for an automatic collection") if automatic? && sort_order == "manual"
  end

  def rules_are_valid
    errors.add(:rules, "need at least one condition") if rules.empty?

    if rules["category_ids"].present?
      ids = Array(rules["category_ids"]).map(&:to_i)
      known = Category.where(org_id: org_id, id: ids).count
      errors.add(:rules, "include a category that isn't in this store") if known != ids.uniq.size
    end

    prices = rules.values_at("min_price", "max_price").map { |value| value.present? ? BigDecimal(value.to_s) : nil }
    errors.add(:rules, "have a negative price") if prices.compact.any?(&:negative?)
    errors.add(:rules, "have a minimum price above the maximum") if prices.all? && prices[0] > prices[1]

    if rules.key?("added_within_days") && !rules["added_within_days"].to_i.between?(1, 365)
      errors.add(:rules, "can only look back 1 to 365 days for new products")
    end

    if rules["attribute_key"].present? ^ rules["attribute_value"].present?
      errors.add(:rules, "need both an attribute name and a value")
    end
  rescue ArgumentError
    errors.add(:rules, "have a price that isn't a number")
  end
end
