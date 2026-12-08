# frozen_string_literal: true

require "test_helper"

module Ai
  class ProductRetrievalServiceTest < ActiveSupport::TestCase
    setup do
      @org_a = organizations(:default)
      @org_b = Organization.create!(name: "Competitor Store", slug: "competitor-store-unique")

      @cat_parent = Category.create!(name: "Apparel", organization: @org_a)
      @cat_child = Category.create!(name: "Winter Jackets", parent: @cat_parent, organization: @org_a)
      @cat_unrelated = Category.create!(name: "Footwear", organization: @org_a)

      # Create distinct 384-dim unit vectors to test ranking accurately
      # Vector 1: heavily weighted at index 0 (closest to target query)
      @vec_jacket = Array.new(384) { 0.0 }
      @vec_jacket[0] = 1.0

      # Vector 2: moderately weighted at index 0, also index 1
      @vec_hoodie = Array.new(384) { 0.0 }
      @vec_hoodie[0] = 0.7
      @vec_hoodie[1] = 0.7

      # Vector 3: perpendicular / distant (weighted at index 2)
      @vec_distant = Array.new(384) { 0.0 }
      @vec_distant[2] = 1.0

      # Query Vector: heavily matches index 0
      @query_vec = Array.new(384) { 0.0 }
      @query_vec[0] = 1.0

      # Product 1 in Store A: Perfect match, active, in-stock
      @p_jacket = Product.create!(
        name: "Arctic Down Winter Jacket",
        description: "Heavy duty thermal winter coat.",
        status: "active",
        organization: @org_a,
        category: @cat_child,
        variants_attributes: [
          { name: "L", sku: "JCK-L", price: 199.99, stock: 10, is_active: true },
        ]
      )
      @model_id = ::Ai::EmbeddingProvider.current.model_id

      @p_jacket.update_columns(
        embedding: @vec_jacket,
        embedding_source_hash: @p_jacket.calculate_embedding_source_hash,
        embedding_model: @model_id,
        embedded_at: Time.current
      )

      # Product 2 in Store A: Moderate match, active, in-stock
      @p_hoodie = Product.create!(
        name: "Warm Fleece Hoodie",
        description: "Cozy fleece pullover for cold weather.",
        status: "active",
        organization: @org_a,
        category: @cat_parent,
        variants_attributes: [
          { name: "M", sku: "HOD-M", price: 49.99, stock: 5, is_active: true },
        ]
      )
      @p_hoodie.update_columns(
        embedding: @vec_hoodie,
        embedding_source_hash: @p_hoodie.calculate_embedding_source_hash,
        embedding_model: @model_id,
        embedded_at: Time.current
      )

      # Product 3 in Store A: Distant match, active
      @p_distant = Product.create!(
        name: "Summer Linen Pants",
        description: "Breathable pants for hot weather.",
        status: "active",
        organization: @org_a,
        category: @cat_unrelated,
        variants_attributes: [
          { name: "32", sku: "PNT-32", price: 39.99, stock: 20, is_active: true },
        ]
      )
      @p_distant.update_columns(
        embedding: @vec_distant,
        embedding_source_hash: @p_distant.calculate_embedding_source_hash,
        embedding_model: @model_id,
        embedded_at: Time.current
      )

      # Product 4 in Store B (Competitor): Perfect match vector, but different org
      @p_competitor = Product.create!(
        name: "Competitor Arctic Down Winter Jacket",
        description: "Exact same jacket in competitor catalog.",
        status: "active",
        organization: @org_b,
        category: Category.create!(name: "Outdoors", organization: @org_b),
        variants_attributes: [
          { name: "L", sku: "COMP-JCK-L", price: 189.99, stock: 15, is_active: true },
        ]
      )
      @p_competitor.update_columns(
        embedding: @vec_jacket,
        embedding_source_hash: @p_competitor.calculate_embedding_source_hash,
        embedding_model: @model_id,
        embedded_at: Time.current
      )

      @fake_provider = FakeEmbeddingProvider.new(default_vector: @query_vec, model_id: @model_id)
    end

    test "similarity ranking orders most relevant products first with distance metadata" do
      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )

      assert result.success?
      assert_equal 3, result.products.length

      # p_jacket (distance 0.0) must come before p_hoodie (distance ~0.29) and p_distant (distance 1.0)
      assert_equal @p_jacket.id, result.products[0].id
      assert_equal @p_hoodie.id, result.products[1].id
      assert_equal @p_distant.id, result.products[2].id

      # Verify distance and similarity metadata on hits
      first_hit = result.hits[0]
      assert_in_delta 0.0, first_hit.cosine_distance, 0.001
      assert_in_delta 1.0, first_hit.cosine_similarity, 0.001

      second_hit = result.hits[1]
      assert second_hit.cosine_distance > first_hit.cosine_distance
      assert second_hit.cosine_similarity < first_hit.cosine_similarity
    end

    test "strictly enforces store isolation in SQL and never leaks products across organizations" do
      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )

      assert result.success?
      product_ids = result.products.map(&:id)

      assert_includes product_ids, @p_jacket.id
      assert_not_includes product_ids, @p_competitor.id, "Store B products must NEVER be returned under Store A context"

      # Calling under Store B returns Store B products only
      result_b = ProductRetrievalService.call(
        organization: @org_b,
        query_embedding: @query_vec,
        max_distance: 1.0
      )
      assert result_b.success?
      assert_equal [@p_competitor.id], result_b.products.map(&:id)
    end

    test "fails cleanly when store/organization context is missing" do
      result = ProductRetrievalService.call(
        organization: nil,
        org_id: nil,
        query_embedding: @query_vec
      )

      assert_not result.success?
      assert_equal :missing_organization, result.error_type
      assert_empty result.products
    end

    test "strictly excludes inactive and archived products" do
      @p_jacket.update_column(:status, "inactive")

      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )

      assert result.success?
      product_ids = result.products.map(&:id)
      assert_not_includes product_ids, @p_jacket.id, "Inactive products must not appear in search results"

      @p_jacket.update_column(:status, "archived")
      result_2 = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )
      assert_not_includes result_2.products.map(&:id), @p_jacket.id, "Archived products must not appear in search results"
    end

    test "strictly excludes products with missing or stale embeddings" do
      # Missing embedding
      @p_jacket.update_columns(embedding: nil)

      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )
      assert_not_includes result.products.map(&:id), @p_jacket.id

      # Stale embedding (product description was edited without recalculating vector)
      @p_jacket.update_columns(embedding: @vec_jacket) # restore vector
      @p_jacket.update_column(:description, "Brand new un-embedded description content")
      assert @p_jacket.embedding_stale?

      result_stale = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        exclude_stale: true,
        max_distance: 1.0
      )
      assert_not_includes result_stale.products.map(&:id), @p_jacket.id, "Stale products must be excluded when exclude_stale is true"
    end

    test "applies price filters dynamically against current ProductVariant records" do
      # p_jacket is $199.99, p_hoodie is $49.99, p_distant is $39.99
      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        filters: { max_price: 100.00 },
        max_distance: 1.0
      )

      assert result.success?
      product_ids = result.products.map(&:id)
      assert_not_includes product_ids, @p_jacket.id, "$199.99 jacket must be excluded when max_price is 100"
      assert_includes product_ids, @p_hoodie.id
      assert_includes product_ids, @p_distant.id

      # Minimum price filter
      result_min = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        filters: { min_price: 150.00 },
        max_distance: 1.0
      )
      assert_equal [@p_jacket.id], result_min.products.map(&:id)
    end

    test "applies inventory stock filter dynamically against current ProductVariant records" do
      # Set stock of p_jacket's only variant to 0
      @p_jacket.variants.first.update_column(:stock, 0)

      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        filters: { in_stock: true },
        max_distance: 1.0
      )

      assert result.success?
      product_ids = result.products.map(&:id)
      assert_not_includes product_ids, @p_jacket.id, "Out of stock product must be excluded when in_stock is true"
      assert_includes product_ids, @p_hoodie.id
    end

    test "applies category filter including child subcategories" do
      # Query with parent category Apparel (should match jacket in child category and hoodie in parent category)
      result_parent = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        filters: { category_id: @cat_parent.id },
        max_distance: 1.0
      )
      assert result_parent.success?
      assert_equal [@p_jacket.id, @p_hoodie.id], result_parent.products.map(&:id)

      # Query with child category Winter Jackets (should match jacket only)
      result_child = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        filters: { category_id: @cat_child.id },
        max_distance: 1.0
      )
      assert result_child.success?
      assert_equal [@p_jacket.id], result_child.products.map(&:id)
    end

    test "enforces max_distance minimum relevance policy and returns empty when no products qualify" do
      # Strict max_distance of 0.1 (only jacket has distance <= 0.1)
      result_strict = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 0.1
      )
      assert result_strict.success?
      assert_equal [@p_jacket.id], result_strict.products.map(&:id)

      # Unmatchable max_distance of 0.0 (except exact identical vector with margin)
      result_empty = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: Array.new(384) { 0.5 },
        max_distance: 0.05
      )
      assert result_empty.success?
      assert_empty result_empty.products
      assert result_empty.empty?
    end

    test "respects configurable result limits" do
      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        limit: 1,
        max_distance: 1.0
      )
      assert result.success?
      assert_equal 1, result.products.length
      assert_equal @p_jacket.id, result.products.first.id
    end

    test "uses deterministic tie-breaking by ID for identical distances" do
      # Create another product with the exact same vector as p_jacket
      p_jacket_clone = Product.create!(
        name: "Twin Winter Jacket",
        status: "active",
        organization: @org_a,
        category: @cat_child,
        variants_attributes: [{ name: "Std", sku: "TWN-01", price: 199.99, stock: 5 }]
      )
      p_jacket_clone.update_columns(
        embedding: @vec_jacket,
        embedding_source_hash: p_jacket_clone.calculate_embedding_source_hash,
        embedding_model: @model_id,
        embedded_at: Time.current
      )

      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        limit: 2,
        max_distance: 0.1
      )
      assert result.success?
      assert_equal 2, result.products.length
      # Smaller ID must come first deterministically
      expected_order = [@p_jacket.id, p_jacket_clone.id].sort
      assert_equal expected_order, result.products.map(&:id)
    end

    test "handles query text embedding via provider and distinguishes provider failures" do
      # Successful query text embedding
      result = ProductRetrievalService.call(
        organization: @org_a,
        query: "winter thermal outerwear",
        provider: @fake_provider,
        max_distance: 1.0
      )
      assert result.success?
      assert_includes result.products.map(&:id), @p_jacket.id

      # Simulated provider error (rate limit / network)
      failing_provider = FakeEmbeddingProvider.new
      failing_provider.error_to_raise = RateLimitError.new("OpenAI quota exceeded")

      result_failed = ProductRetrievalService.call(
        organization: @org_a,
        query: "winter thermal outerwear",
        provider: failing_provider
      )
      assert_not result_failed.success?
      assert_equal :provider_error, result_failed.error_type
      assert_match(/quota exceeded/i, result_failed.error)
      assert_empty result_failed.products
    end

    test "rejects malformed query embeddings and blank queries" do
      # 1. Blank query text
      res_blank = ProductRetrievalService.call(
        organization: @org_a,
        query: "   \t\n  "
      )
      assert_not res_blank.success?
      assert_equal :invalid_query, res_blank.error_type

      # 2. Wrong dimensions (512 instead of 384)
      res_dim = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: [0.1, 0.2, 0.3]
      )
      assert_not res_dim.success?
      assert_equal :invalid_embedding, res_dim.error_type

      # 3. Non-numeric elements
      bad_vec = Array.new(384) { 0.1 }
      bad_vec[5] = "not_a_number"
      res_nan = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: bad_vec
      )
      assert_not res_nan.success?
      assert_equal :invalid_embedding, res_nan.error_type
    end

    test "preloads associations and avoids N+1 queries during serialization" do
      result = ProductRetrievalService.call(
        organization: @org_a,
        query_embedding: @query_vec,
        max_distance: 1.0
      )
      assert result.success?
      assert result.products.any?

      # Verify Blueprint serialization executes without N+1 queries
      assert_queries_count(0) do
        # Associations already eagerly loaded; accessing them should not execute additional SELECTs
        result.products.each do |p|
          _ = p.category&.name
          _ = p.variants.map(&:price)
          _ = p.product_attributes.map(&:key)
          _ = p.images.attachments.to_a
        end
      end
    end

    private

    def assert_queries_count(expected_count)
      count = 0
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
        unless payload[:name].in?(%w[SCHEMA CACHE]) || payload[:sql].include?("TRANSACTION")
          count += 1
        end
      end

      yield

      ActiveSupport::Notifications.unsubscribe(subscriber)
      assert_equal expected_count, count, "Expected #{expected_count} SQL queries, but #{count} were executed"
    end

    test "asks the vector index to keep scanning until the store's filters are satisfied" do
      statements = []
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| statements << payload[:sql] }

      ProductRetrievalService.call(org_id: @org_a.id, query: "winter jacket", provider: @fake_provider)

      iterative = statements.index { |sql| sql.include?("SET LOCAL hnsw.iterative_scan = strict_order") }
      nearest = statements.index { |sql| sql.include?("<=>") }
      assert iterative, "iterative scan was not enabled"
      assert_operator iterative, :<, nearest
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end
  end
end
