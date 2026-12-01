# frozen_string_literal: true

require "test_helper"

module Ai
  # The shopping assistant's price, stock and category constraints on a product scope.
  class ProductFiltersTest < ActiveSupport::TestCase
    setup do
      @store = organizations(:default)
      @tee = products(:tshirt) # Medium: ₹29.99, in stock
      @tee.variants.create!(name: "Premium", sku: "TEE-PREMIUM", price: 900, stock: 0)
    end

    def matches?(filters)
      ProductFilters.apply(Product.where(org_id: @store.id), filters, org_id: @store.id).exists?(@tee.id)
    end

    test "a price range and in stock must be met by the same variant" do
      assert matches?(max_price: 100, in_stock: true), "the ₹29.99 variant is in stock"
      assert matches?(min_price: 500), "the ₹900 variant is in the range"
      assert_not matches?(min_price: 500, in_stock: true), "nothing from ₹500 is in stock"
      assert matches?({})
    end

    test "a category covers its subcategories at any depth, within the store" do
      shirts = Category.create!(org_id: @store.id, name: "Shirts", parent: categories(:clothing))
      linen = Category.create!(org_id: @store.id, name: "Linen", parent: shirts)
      @tee.update!(category: linen)
      other_store = Organization.create!(name: "Other Store", slug: "other-store-filters")
      foreign = Category.create!(org_id: other_store.id, name: "Foreign")

      assert matches?(category_id: categories(:clothing).id), "two levels down"
      assert matches?(category_ids: "#{shirts.id},#{foreign.id}")
      assert_not matches?(category_id: foreign.id), "another store's category matches nothing"
    end
  end
end
