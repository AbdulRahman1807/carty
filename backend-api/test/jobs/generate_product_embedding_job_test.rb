# frozen_string_literal: true

require "test_helper"

class GenerateProductEmbeddingJobTest < ActiveJob::TestCase
  setup do
    @org = organizations(:default)
    @category = categories(:clothing)
    @product = Product.create!(
      name: "Smart Audio Headphones",
      description: "Noise canceling wireless over-ear headphones with 30hr battery life.",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [
        { name: "Matte Black", sku: "HP-BLK-01", price: 299.00, stock: 25, is_active: true }
      ],
      product_attributes_attributes: [
        { key: "Connectivity", value: "Bluetooth 5.3" }
      ]
    )

    @fake_provider = Ai::FakeEmbeddingProvider.new
  end

  test "successfully generates, validates, and persists embedding vector, source hash, and timestamp" do
    assert_nil @product.embedding
    assert_nil @product.embedding_source_hash
    assert_nil @product.embedded_at

    expected_hash = @product.calculate_embedding_source_hash

    Ai::EmbeddingProvider.with_provider(@fake_provider) do
      GenerateProductEmbeddingJob.perform_now(@product.id)
    end

    @product.reload
    assert_equal 1, @fake_provider.call_count
    assert_equal 384, @product.embedding.length
    assert_equal expected_hash, @product.embedding_source_hash
    assert_not_nil @product.embedded_at
    assert @product.embedding_synced?
    refute @product.embedding_stale?
  end

  test "idempotently skips API call when embedding is already current" do
    # First run
    Ai::EmbeddingProvider.with_provider(@fake_provider) do
      GenerateProductEmbeddingJob.perform_now(@product.id)
    end

    assert_equal 1, @fake_provider.call_count

    # Second run for same product
    Ai::EmbeddingProvider.with_provider(@fake_provider) do
      GenerateProductEmbeddingJob.perform_now(@product.id)
    end

    # Call count MUST remain 1 because it skipped the API call
    assert_equal 1, @fake_provider.call_count
  end

  test "detects in-flight document modifications and refuses to write stale embeddings" do
    # We will simulate an edit occurring right when the provider generates the embedding
    in_flight_provider = Object.new
    product_to_modify = @product

    in_flight_provider.define_singleton_method(:generate_embedding) do |_doc, input_type: :query|
      # In the middle of the API call, another process or admin edits the product!
      product_to_modify.update_columns(name: "Ultra Smart Audio Headphones v2")
      Array.new(384) { 0.1234 }
    end

    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [@product.id]) do
      GenerateProductEmbeddingJob.perform_now(@product.id, provider: in_flight_provider)
    end

    @product.reload
    # Crucial assertion: the stale vector must NOT be persisted!
    assert_nil @product.embedding
    assert_nil @product.embedding_source_hash
    assert_nil @product.embedded_at
  end

  test "handles deleted products gracefully without raising errors" do
    deleted_id = 999_999_999

    assert_nothing_raised do
      Ai::EmbeddingProvider.with_provider(@fake_provider) do
        GenerateProductEmbeddingJob.perform_now(deleted_id)
      end
    end

    assert_equal 0, @fake_provider.call_count
  end

  test "safely cleans up and skips embedding when product is inactive or archived" do
    # Pre-populate embedding metadata
    @product.update_columns(
      embedding: Array.new(384) { 0.5 },
      embedding_source_hash: "old_hash",
      embedded_at: 1.day.ago,
      status: "inactive"
    )

    Ai::EmbeddingProvider.with_provider(@fake_provider) do
      GenerateProductEmbeddingJob.perform_now(@product.id)
    end

    @product.reload
    assert_equal 0, @fake_provider.call_count
    # Inactive product's embedding fields are cleared
    assert_nil @product.embedding
    assert_nil @product.embedding_source_hash
    assert_nil @product.embedded_at
  end

  test "discards job on permanent authentication error without retry" do
    @fake_provider.error_to_raise = Ai::AuthenticationError.new("Invalid API key")

    Ai::EmbeddingProvider.with_provider(@fake_provider) do
      perform_enqueued_jobs do
        # Should not raise to the caller because discard_on catches it
        GenerateProductEmbeddingJob.perform_later(@product.id)
      end
    end

    @product.reload
    assert_nil @product.embedding
  end

  test "retries job on transient network errors" do
    @fake_provider.error_to_raise = Ai::TransientError.new("Temporary network timeout")

    # verify retry_on is configured for TransientError
    retry_rule = GenerateProductEmbeddingJob.rescue_handlers.find do |handler|
      handler[0] == "Ai::TransientError" rescue false
    end
    assert_not_nil retry_rule, "GenerateProductEmbeddingJob must have retry_on configured for Ai::TransientError"
  end

  test "discards job on validation error with invalid dimensions" do
    bad_dim_provider = Ai::FakeEmbeddingProvider.new(dimensions: 512)

    Ai::EmbeddingProvider.with_provider(bad_dim_provider) do
      perform_enqueued_jobs do
        GenerateProductEmbeddingJob.perform_later(@product.id)
      end
    end

    @product.reload
    assert_nil @product.embedding
  end
end
