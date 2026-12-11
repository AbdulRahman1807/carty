class ProductVariant < ApplicationRecord
  belongs_to :product
  has_many :order_items, dependent: :restrict_with_error
  has_many :cart_items, dependent: :destroy

  # A product chosen by colour and size names its variants "Black / M" (see Product#option_names).
  OPTION_SEPARATOR = " / "

  validates :sku, presence: true, uniqueness: true, unless: :marked_for_destruction?
  validates :price, presence: true, unless: :marked_for_destruction?
  validates :price, numericality: { greater_than_or_equal_to: 0 },
          if: -> { price.present? && !marked_for_destruction? }
  # The printed MRP (inclusive of all taxes), optional; the price can't be above it.
  validates :mrp, numericality: { greater_than: 0 }, allow_nil: true, unless: :marked_for_destruction?
  validate :price_within_mrp, unless: :marked_for_destruction?
  validates :stock, presence: true, unless: :marked_for_destruction?
  validates :stock, numericality: { only_integer: true, greater_than_or_equal_to: 0 },
          if: -> { stock.present? && !marked_for_destruction? }

  after_commit :refresh_product_search_terms, on: [:create, :update, :destroy]
  after_commit :sync_parent_product_embedding, on: [:create, :update, :destroy]

  # Puts units back into stock: quantities is { variant_id => units }. The rows are locked up front
  # in ascending id order, as checkout locks them (OrderPlacement#reserve_items!), so a restock and a
  # checkout touching the same variants can't each hold one row and wait for the other.
  def self.restock!(quantities)
    quantities = quantities.reject { |id, units| id.nil? || units.to_i.zero? }
    where(id: quantities.keys).order(:id).lock.each do |variant|
      variant.update!(stock: variant.stock + quantities.fetch(variant.id))
    end
  end

  # The choices this variant is named by: "Black / M" is ["Black", "M"].
  def option_values
    name.to_s.split(OPTION_SEPARATOR, -1).map(&:strip)
  end

  private

  def price_within_mrp
    return if mrp.nil? || price.nil? || price <= mrp

    errors.add(:price, "can't be more than the MRP (#{Inr.format(mrp)})")
  end

  # Active variants' names are part of the product's search terms.
  def refresh_product_search_terms
    return unless destroyed? || previously_new_record? || saved_change_to_name? || saved_change_to_is_active?

    Product.refresh_search_terms(product_id)
  end

  def sync_parent_product_embedding
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    target_product = product || Product.find_by(id: product_id)
    return unless target_product&.embedding_eligible?

    # Volatile fields (price, stock, sku) do not affect embedding document
    if destroyed? || previously_new_record? || saved_change_to_name? || saved_change_to_is_active?
      GenerateProductEmbeddingJob.perform_later(target_product.id)
    end
  end
end
