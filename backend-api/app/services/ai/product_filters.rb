# frozen_string_literal: true

module Ai
  # The shopper's structured constraints, applied to a Product scope by every retriever:
  # price range (any active variant within it), in stock (any active variant with stock), and
  # category (including its direct subcategories, within the same store).
  module ProductFilters
    module_function

    def apply(scope, filters, org_id:)
      filters = (filters || {}).with_indifferent_access
      scope = price(scope, filters)
      scope = stock(scope, filters)
      category(scope, filters, org_id)
    end

    def price(scope, filters)
      min_price = decimal(filters[:min_price])
      max_price = decimal(filters[:max_price])
      return scope if min_price.nil? && max_price.nil?

      variants = ProductVariant.where(is_active: true)
      variants = variants.where(price: min_price..) if min_price
      variants = variants.where(price: ..max_price) if max_price
      scope.where(id: variants.select(:product_id))
    end

    def stock(scope, filters)
      in_stock = filters[:in_stock].nil? ? filters[:in_stock_only] : filters[:in_stock]
      return scope unless in_stock.to_s.strip.downcase.in?(%w[true 1 yes t])

      scope.where(id: ProductVariant.where(is_active: true).where("product_variants.stock > 0").select(:product_id))
    end

    def category(scope, filters, org_id)
      raw = filters[:category_id] || filters[:category_ids]
      ids = (raw.is_a?(Array) ? raw : raw.to_s.split(",")).map { |id| id.to_s.strip.to_i }.select(&:positive?)
      return scope if ids.empty?

      children = Category.where(org_id: org_id, parent_id: ids).pluck(:id)
      scope.where(category_id: (ids + children).uniq)
    end

    # A non-negative decimal from a filter value, or nil.
    def decimal(value)
      str = value.to_s.strip
      return nil unless str.match?(/\A\d+(\.\d+)?\z/)

      BigDecimal(str)
    end
  end
end
