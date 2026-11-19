# frozen_string_literal: true

require "test_helper"
require "rake"

module Ai
  class ModelMigrationAndBackfillTest < ActiveSupport::TestCase
    setup do
      @org = organizations(:default)
      @category = Category.create!(name: "Migration Test Category", organization: @org)

      @vec = Array.new(384) { 0.0 }
      @vec[0] = 1.0

      # Product 1: legacy row with NULL embedding_model
      @p_legacy = Product.create!(
        name: "Legacy Product Without Model",
        description: "Embedded before model tracking existed.",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [{ name: "Def", sku: "LEG-01", price: 20.0, stock: 5, is_active: true }]
      )
      @p_legacy.update_columns(
        embedding: @vec,
        embedding_source_hash: @p_legacy.calculate_embedding_source_hash,
        embedding_model: nil,
        embedded_at: Time.current
      )

      # Product 2: embedded with dev-keyword-v1
      @p_dev = Product.create!(
        name: "Dev Model Jacket",
        description: "Embedded with dev-keyword-v1.",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [{ name: "Def", sku: "DEV-01", price: 50.0, stock: 5, is_active: true }]
      )
      @p_dev.update_columns(
        embedding: @vec,
        embedding_source_hash: @p_dev.calculate_embedding_source_hash,
        embedding_model: "dev-keyword-v1",
        embedded_at: Time.current
      )

      # Product 3: embedded with text-embedding-3-small
      @p_openai = Product.create!(
        name: "OpenAI Model Coat",
        description: "Embedded with text-embedding-3-small.",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [{ name: "Def", sku: "OAI-01", price: 100.0, stock: 5, is_active: true }]
      )
      @p_openai.update_columns(
        embedding: @vec,
        embedding_source_hash: @p_openai.calculate_embedding_source_hash,
        embedding_model: "text-embedding-3-small",
        embedded_at: Time.current
      )
    end

    test "retrieval strictly excludes products with NULL embedding_model to prevent exposing stale vectors" do
      provider = FakeEmbeddingProvider.new(model_id: "text-embedding-3-small", default_vector: @vec)

      res = ProductRetrievalService.call(
        organization: @org,
        query: "jacket",
        provider: provider
      )

      assert res.success?
      retrieved_ids = res.products.map(&:id)

      assert_includes retrieved_ids, @p_openai.id
      assert_not_includes retrieved_ids, @p_legacy.id, "Legacy row with NULL embedding_model must NOT be retrieved"
      assert_not_includes retrieved_ids, @p_dev.id, "Row with dev-keyword-v1 must NOT be retrieved for text-embedding-3-small"
    end

    test "Product#embedding_synced? requires explicit model match and rejects NULL model" do
      # Legacy product with NULL model is never considered synced
      assert_not @p_legacy.embedding_synced?("text-embedding-3-small")
      assert_not @p_legacy.embedding_synced?("dev-keyword-v1")
      assert_not @p_legacy.embedding_synced?

      # Dev product matches dev-keyword-v1, but is stale for text-embedding-3-small
      assert @p_dev.embedding_synced?("dev-keyword-v1")
      assert_not @p_dev.embedding_synced?("text-embedding-3-small")
      assert @p_dev.embedding_stale?("text-embedding-3-small")

      # OpenAI product matches text-embedding-3-small
      assert @p_openai.embedding_synced?("text-embedding-3-small")
      assert_not @p_openai.embedding_synced?("dev-keyword-v1")
    end

    test "partial backfill allows incremental migration without leaking stale vectors" do
      # Catalog has 1 OpenAI product and 1 Dev product and 1 Legacy product.
      # When customer searches using text-embedding-3-small, only the re-embedded product is eligible:
      provider = FakeEmbeddingProvider.new(model_id: "text-embedding-3-small", default_vector: @vec)
      res = ProductRetrievalService.call(organization: @org, query: "search", provider: provider)
      assert_equal [@p_openai.id], res.products.map(&:id)

      # Now backfill @p_dev using the new provider
      GenerateProductEmbeddingJob.new.perform(@p_dev.id, provider: provider)
      @p_dev.reload

      assert_equal "text-embedding-3-small", @p_dev.embedding_model

      # Immediately, @p_dev becomes eligible for text-embedding-3-small search
      res_after = ProductRetrievalService.call(organization: @org, query: "search", provider: provider)
      assert_includes res_after.products.map(&:id), @p_dev.id
      assert_includes res_after.products.map(&:id), @p_openai.id
      assert_not_includes res_after.products.map(&:id), @p_legacy.id
    end
  end
end
