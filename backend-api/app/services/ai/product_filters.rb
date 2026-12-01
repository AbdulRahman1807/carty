# frozen_string_literal: true

module Ai
  # The shopper's structured constraints, applied to a Product scope by every retriever:
  # price range and in stock (one active variant must meet both), and category (including every
  # subcategory under it, within the same store).
  module ProductFilters
    module_function

    def apply(scope, filters, org_id:)
      filters = (filters || {}).with_indifferent_access
      scope = price_and_stock(scope, filters)
      category(scope, filters, org_id)
    end

    # Price range and stock are both on a variant, and one active variant must meet both, so a
    # product isn't matched by a sold-out variant in the range plus an in-stock one outside it.
    def price_and_stock(scope, filters)
      min_price = decimal(filters[:min_price])
      max_price = decimal(filters[:max_price])
      in_stock = filters[:in_stock].nil? ? filters[:in_stock_only] : filters[:in_stock]
      in_stock = in_stock.to_s.strip.downcase.in?(%w[true 1 yes t])
      return scope if min_price.nil? && max_price.nil? && !in_stock

      variants = ProductVariant.where(is_active: true)
      variants = variants.where("product_variants.stock > 0") if in_stock
      variants = variants.where(price: min_price..) if min_price
      variants = variants.where(price: ..max_price) if max_price
      scope.where(id: variants.select(:product_id))
    end

    def category(scope, filters, org_id)
      raw = filters[:category_id] || filters[:category_ids]
      ids = (raw.is_a?(Array) ? raw : raw.to_s.split(",")).map { |id| id.to_s.strip.to_i }.select(&:positive?)
      return scope if ids.empty?

      store_ids = Category.where(org_id: org_id, id: ids).pluck(:id)
      scope.where(category_id: Category.with_descendant_ids(store_ids))
    end

    # A non-negative decimal from a filter value, or nil.
    def decimal(value)
      str = value.to_s.strip
      return nil unless str.match?(/\A\d+(\.\d+)?\z/)

      BigDecimal(str)
    end
  end
end
