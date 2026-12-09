# frozen_string_literal: true

require "test_helper"

module Ai
  class HybridRetrievalServiceTest < ActiveSupport::TestCase
    setup do
      @org_a = organizations(:default)
      @org_b = Organization.create!(name: "Other Store", slug: "other-store-unique")

      @cat_clothing = Category.create!(name: "Clothing", organization: @org_a)
      @cat_electronics = Category.create!(name: "Electronics", organization: @org_a)
      @cat_other = Category.create!(name: "Clothing", organization: @org_b)

      # Product 1: T-Shirt with active variant and SKU
      @p_shirt = Product.create!(
        name: "Vintage Cotton T-Shirt",
        description: "Soft breathable summer cotton shirt.",
        status: "active",
        organization: @org_a,
        category: @cat_clothing,
        variants_attributes: [{ name: "M", sku: "SHIRT-VNT-M", price: 25.00, stock: 15, is_active: true }]
      )

      # Product 2: Product without embedding (un-embedded catalog item)
      @p_unembedded = Product.create!(
        name: "Linen Summer Shorts",
        description: "Relaxed fit linen shorts.",
        status: "active",
        organization: @org_a,
        category: @cat_clothing,
        variants_attributes: [{ name: "32", sku: "SHRT-32", price: 35.00, stock: 10, is_active: true }]
      )
      @p_unembedded.update_columns(embedding: nil, embedded_at: nil, embedding_model: nil)

      # Product 3: Headphones in Electronics
      @p_headphones = Product.create!(
        name: "Wireless Noise Cancelling Headphones",
        description: "High fidelity wireless Bluetooth headphones.",
        status: "active",
        organization: @org_a,
        category: @cat_electronics,
        variants_attributes: [{ name: "Black", sku: "HDPH-BLK", price: 150.00, stock: 5, is_active: true }]
      )

      # Product 4 in Competitor Org B
      @p_competitor = Product.create!(
        name: "Competitor Vintage Cotton T-Shirt",
        description: "Identical shirt in competitor store.",
        status: "active",
        organization: @org_b,
        category: @cat_other,
        variants_attributes: [{ name: "M", sku: "COMP-SHIRT-M", price: 20.00, stock: 20, is_active: true }]
      )
    end

    test "discovers products by category name even when un-embedded" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "clothing"
      )

      assert result.success?
      product_ids = result.products.map(&:id)

      assert_includes product_ids, @p_shirt.id
      assert_includes product_ids, @p_unembedded.id, "Un-embedded product must be discoverable via category match"
      assert_not_includes product_ids, @p_headphones.id
    end

    test "exact SKU query ranks exact match first" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "SHIRT-VNT-M"
      )

      assert result.success?
      assert_equal @p_shirt.id, result.products.first&.id
    end

    test "strictly enforces organization boundaries" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "Vintage Cotton T-Shirt"
      )

      assert result.success?
      product_ids = result.products.map(&:id)

      assert_includes product_ids, @p_shirt.id
      assert_not_includes product_ids, @p_competitor.id, "Store B products must NEVER leak into Store A results"
    end

    test "applies price constraints dynamically" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "clothing",
        filters: { max_price: 30.00 }
      )

      assert result.success?
      product_ids = result.products.map(&:id)

      assert_includes product_ids, @p_shirt.id # $25.00
      assert_not_includes product_ids, @p_unembedded.id # $35.00 > $30.00
    end

    test "returns empty results for completely irrelevant out-of-catalog queries" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "underwater scuba diving submarine gear"
      )

      assert result.success?
      assert_empty result.products, "Out-of-catalog query must not return unrelated store products"
    end

    test "multi-token out-of-catalog query does not match products on incidental tokens" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "commercial industrial espresso extraction machine"
      )

      assert result.success?
      assert_empty result.products, "Must return no match instead of returning products on isolated token matches"
    end

    test "typo tolerance matches target product without false positives" do
      result = HybridRetrievalService.call(
        organization: @org_a,
        query: "vintge cotton t-shrt"
      )

      assert result.success?
      assert_equal @p_shirt.id, result.products.first&.id
    end

    test "strictly isolates category hierarchy traversal by tenant" do
      parent_a = Category.create!(name: "Parent Dept A", organization: @org_a)
      child_a = Category.create!(name: "Sub Dept A", parent_id: parent_a.id, organization: @org_a)
      p_child_a = Product.create!(
        name: "Dept A Product",
        organization: @org_a,
        category: child_a,
        status: "active",
        variants_attributes: [{ name: "S", sku: "DEPT-A-01", price: 10.0, stock: 1, is_active: true }]
      )

      parent_b = Category.create!(name: "Parent Dept B", organization: @org_b)
      child_b = Category.create!(name: "Sub Dept B", parent_id: parent_b.id, organization: @org_b)
      p_child_b = Product.create!(
        name: "Dept B Product",
        organization: @org_b,
        category: child_b,
        status: "active",
        variants_attributes: [{ name: "S", sku: "DEPT-B-01", price: 10.0, stock: 1, is_active: true }]
      )

      # 1. Searching Org A with Org A's parent category returns Org A's child product
      res_a = HybridRetrievalService.call(
        organization: @org_a,
        query: "Product",
        filters: { category_id: parent_a.id }
      )
      assert res_a.success?
      assert_includes res_a.products.map(&:id), p_child_a.id
      assert_not_includes res_a.products.map(&:id), p_child_b.id

      # 2. Searching Org A using Org B's category ID must NEVER leak Org B's products
      res_cross = HybridRetrievalService.call(
        organization: @org_a,
        query: "Product",
        filters: { category_id: parent_b.id }
      )
      assert res_cross.success?
      assert_not_includes res_cross.products.map(&:id), p_child_b.id
      assert_empty res_cross.products
    end
    test "corrects misspellings against the store's own catalogue" do
      result = HybridRetrievalService.call(organization: @org_a, query: "wireles hedphones")

      assert result.success?
      assert_equal @p_headphones.id, result.products.first&.id
      assert_includes result.hits.first.matched_by, :keyword
    end

    test "keyword search needs every term of a two-term query" do
      # Only "linen" matches the shorts, which have no embedding, so nothing else can find them.
      result = HybridRetrievalService.call(organization: @org_a, query: "linen trousers")

      assert result.success?
      assert_not_includes result.products.map(&:id), @p_unembedded.id
    end

    test "a product found by several retrievers ranks by their fused reciprocal ranks" do
      GenerateProductEmbeddingJob.perform_now(@p_shirt.id)
      result = HybridRetrievalService.call(organization: @org_a, query: "cotton shirt")

      hit = result.hits.first
      assert_equal @p_shirt.id, hit.product.id
      assert_includes hit.matched_by, :keyword
      assert_includes hit.matched_by, :semantic
      assert_in_delta hit.matched_by.size / 61.0, hit.score, 1e-6, "each retriever ranked it first: 1 / (60 + 1) apiece"
      assert_equal 0.0, hit.cosine_distance
    end

    test "falls back to keyword search when the embedding model fails" do
      failing = FakeEmbeddingProvider.new
      failing.error_to_raise = TransientError.new("model unavailable")

      result = HybridRetrievalService.call(organization: @org_a, query: "noise cancelling headphones", provider: failing)

      assert result.success?
      assert_equal [@p_headphones.id], result.products.map(&:id)
      assert_not_includes result.hits.first.matched_by, :semantic
    end

    test "finds products under a renamed category with no code change" do
      @cat_electronics.update!(name: "Audio Gear")

      result = HybridRetrievalService.call(organization: @org_a, query: "audio gear")

      assert_equal [@p_headphones.id], result.products.map(&:id)
    end

    test "includes the products the conversation is about" do
      result = HybridRetrievalService.call(organization: @org_a, query: "is it in stock",
                                           filters: { referenced_product_ids: [@p_headphones.id, @p_competitor.id] })

      assert_includes result.products.map(&:id), @p_headphones.id
      assert_not_includes result.products.map(&:id), @p_competitor.id, "another store's product is never included"
    end

    test "an empty query browses the store's in-stock products, within the filters" do
      @p_headphones.variants.update_all(stock: 0)

      result = HybridRetrievalService.call(organization: @org_a, query: "", limit: 5)

      assert result.success?
      assert_equal [:browse], result.hits.flat_map(&:matched_by).uniq
      assert_includes result.products, @p_shirt
      assert_not_includes result.products, @p_headphones, "sold out"
      assert_not_includes result.products, @p_competitor, "another store"

      cheap = HybridRetrievalService.call(organization: @org_a, query: "", filters: { max_price: 30 })
      assert_includes cheap.products, @p_shirt
      assert_not_includes cheap.products, @p_unembedded, "over the price limit"
    end

    test "browsing does not add the store's products to a follow-up about one product" do
      result = HybridRetrievalService.call(organization: @org_a, query: "", filters: { referenced_product_ids: [@p_shirt.id] })

      assert_equal [@p_shirt.id], result.products.map(&:id)
    end

    test "finds the products of a collection named in the query, though no product text says so" do
      collection = Collection.create!(name: "Summer Edit", organization: @org_a, kind: "manual")
      collection.replace_products!([@p_shirt.id, @p_headphones.id])
      Collection.create!(name: "Summer Edit Hidden", organization: @org_a, kind: "manual", is_active: false)
                .replace_products!([@p_unembedded.id])
      Collection.create!(name: "Summer Edit", organization: @org_b, kind: "manual")
                .replace_products!([@p_competitor.id])

      result = HybridRetrievalService.call(organization: @org_a, query: "summer edit")

      assert_equal [@p_shirt.id, @p_headphones.id], result.products.map(&:id)
      assert(result.hits.all? { |hit| hit.matched_by.include?(:collection) })
    end

    test "a rule-based collection follows its rules at query time" do
      collection = Collection.create!(name: "Everything Electronic", organization: @org_a, kind: "automatic",
                                      sort_order: "newest", rules: { "category_ids" => [@cat_electronics.id] })

      assert_equal [@p_headphones.id], HybridRetrievalService.call(organization: @org_a, query: "everything electronic").products.map(&:id)

      collection.update!(rules: { "category_ids" => [@cat_clothing.id] })

      result = HybridRetrievalService.call(organization: @org_a, query: "everything electronic")
      assert_not_includes result.products, @p_headphones
      assert_includes result.products, @p_shirt
    end

    test "a query that merely shares a word with a collection name does not pull its products in" do
      Collection.create!(name: "Summer Edit", organization: @org_a, kind: "manual").replace_products!([@p_headphones.id])

      result = HybridRetrievalService.call(organization: @org_a, query: "summer shorts")

      assert_not_includes result.products, @p_headphones
    end

    test "retrievers: runs only the named retrievers, for the benchmark's ablations" do
      result = HybridRetrievalService.call(organization: @org_a, query: "vintage cotton", retrievers: [:keyword],
                                           provider: FakeEmbeddingProvider.new)

      assert result.success?
      assert_includes result.products.map(&:id), @p_shirt.id
      assert(result.hits.all? { |hit| hit.matched_by == [:keyword] })
    end
  end
end
