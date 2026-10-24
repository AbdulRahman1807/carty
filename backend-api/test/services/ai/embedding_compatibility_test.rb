# frozen_string_literal: true

require "test_helper"

module Ai
  class EmbeddingCompatibilityTest < ActiveSupport::TestCase
    setup do
      @org = organizations(:default)
      @category = Category.create!(name: "Test Apparel", organization: @org)

      @vec = Array.new(1536) { 0.0 }
      @vec[0] = 1.0

      @product = Product.create!(
        name: "Compatibility Test Jacket",
        description: "Tested for model identity and dimensional safety.",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [
          { name: "Standard", sku: "CMP-01", price: 99.99, stock: 5, is_active: true }
        ]
      )
      @doc_hash = @product.calculate_embedding_source_hash

      @product.update_columns(
        embedding: @vec,
        embedding_source_hash: @doc_hash,
        embedding_model: "text-embedding-3-small",
        embedded_at: Time.current
      )
    end

    test "Product#embedding_synced? verifies model identity match" do
      # Matching model identity is synced
      assert @product.embedding_synced?("text-embedding-3-small")
      refute @product.embedding_stale?("text-embedding-3-small")

      # Mismatched model identity is marked stale
      refute @product.embedding_synced?("dev-keyword-v1")
      assert @product.embedding_stale?("dev-keyword-v1")

      refute @product.embedding_synced?("other-vendor-model-v2")
      assert @product.embedding_stale?("other-vendor-model-v2")
    end

    test "GenerateProductEmbeddingJob records active provider model_id" do
      fake_provider = FakeEmbeddingProvider.new(model_id: "vendor-model-alpha-v1")

      GenerateProductEmbeddingJob.new.perform(@product.id, provider: fake_provider)
      @product.reload

      assert_equal "vendor-model-alpha-v1", @product.embedding_model
      assert @product.embedded_at.present?
      assert_equal @doc_hash, @product.embedding_source_hash
    end

    test "GenerateProductEmbeddingJob re-embeds when catalog model changes even if source hash is unchanged" do
      # Initial state: embedded with text-embedding-3-small
      assert_equal "text-embedding-3-small", @product.embedding_model

      # New provider with different model_id
      new_provider = FakeEmbeddingProvider.new(model_id: "dev-keyword-v1")
      assert_equal 0, new_provider.call_count

      # Job should not skip because model_id does not match
      GenerateProductEmbeddingJob.new.perform(@product.id, provider: new_provider)

      assert_equal 1, new_provider.call_count, "Expected job to execute embedding call because model changed"
      @product.reload
      assert_equal "dev-keyword-v1", @product.embedding_model
    end

    test "ProductRetrievalService rejects vector dimensions mismatching active provider" do
      invalid_vec = Array.new(512) { 0.1 } # 512 dims instead of 1536

      res = ProductRetrievalService.call(
        organization: @org,
        query_embedding: invalid_vec
      )

      refute res.success?
      assert_equal :invalid_embedding, res.error_type
      assert_match(/expected 1536, got 512/i, res.error)
    end

    test "ProductRetrievalService excludes products embedded with incompatible model identity" do
      # Product 1 is embedded with text-embedding-3-small
      @product.update_columns(embedding_model: "text-embedding-3-small")

      # Product 2 in same store is embedded with dev-keyword-v1
      p2 = Product.create!(
        name: "Dev Model Shoes",
        description: "Embedded under dev model.",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [
          { name: "Default", sku: "DEV-SH-01", price: 49.99, stock: 10, is_active: true }
        ]
      )
      p2.update_columns(
        embedding: @vec,
        embedding_source_hash: p2.calculate_embedding_source_hash,
        embedding_model: "dev-keyword-v1",
        embedded_at: Time.current
      )

      # Querying with text-embedding-3-small provider must exclude p2
      provider_openai = FakeEmbeddingProvider.new(model_id: "text-embedding-3-small", default_vector: @vec)
      res_openai = ProductRetrievalService.call(
        organization: @org,
        query: "jacket",
        provider: provider_openai
      )

      assert res_openai.success?
      retrieved_ids = res_openai.products.map(&:id)
      assert_includes retrieved_ids, @product.id
      refute_includes retrieved_ids, p2.id, "Product embedded with dev-keyword-v1 must not be returned for text-embedding-3-small query"

      # Querying with dev-keyword-v1 provider must exclude @product
      provider_dev = FakeEmbeddingProvider.new(model_id: "dev-keyword-v1", default_vector: @vec)
      res_dev = ProductRetrievalService.call(
        organization: @org,
        query: "jacket",
        provider: provider_dev
      )

      assert res_dev.success?
      retrieved_dev_ids = res_dev.products.map(&:id)
      assert_includes retrieved_dev_ids, p2.id
      refute_includes retrieved_dev_ids, @product.id, "Product embedded with text-embedding-3-small must not be returned for dev-keyword-v1 query"
    end
  end
end
