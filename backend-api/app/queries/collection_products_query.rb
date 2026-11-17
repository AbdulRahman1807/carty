# frozen_string_literal: true

# The active products of a collection, in its sort order. Manual collections take their
# hand-picked products; automatic ones evaluate their rules (Collection::RULE_KEYS). Category,
# price, stock and sorting reuse ProductSearchQuery, so a collection matches what the same
# filters show on the shop page.
class CollectionProductsQuery
  def initialize(collection)
    @collection = collection
  end

  def call
    relation = @collection.manual? ? Product.where(id: @collection.collection_products.select(:product_id)) : Product.all
    scope = ProductSearchQuery.new(relation, search_params, current_store: @collection.organization).call
    scope = apply_attribute_rule(scope)
    scope = apply_recency_rule(scope)
    hand_picked_order? ? hand_picked(scope) : scope
  end

  private

  def rules
    @collection.automatic? ? @collection.rules : {}
  end

  def search_params
    {
      category_ids: rules["category_ids"].presence,
      min_price: rules["min_price"].presence,
      max_price: rules["max_price"].presence,
      in_stock: (true if rules["in_stock_only"]),
      sort: (@collection.sort_order unless hand_picked_order?),
    }.compact
  end

  def hand_picked_order?
    @collection.manual? && @collection.sort_order == "manual"
  end

  # Matches the attribute exactly, ignoring case (e.g. Material = Linen).
  def apply_attribute_rule(scope)
    key = rules["attribute_key"].to_s.strip.downcase
    value = rules["attribute_value"].to_s.strip.downcase
    return scope if key.blank? || value.blank?

    scope.where(id: ProductAttribute.where("LOWER(product_attributes.key) = ? AND LOWER(product_attributes.value) = ?", key, value)
                                    .select(:product_id))
  end

  def apply_recency_rule(scope)
    days = rules["added_within_days"].to_i
    days.positive? ? scope.where(products: { created_at: days.days.ago.. }) : scope
  end

  def hand_picked(scope)
    scope.joins(:collection_products)
         .where(collection_products: { collection_id: @collection.id })
         .reorder("collection_products.position ASC, products.id ASC")
  end
end
