# frozen_string_literal: true

require "test_helper"

class EmbeddingFreshnessJobTest < ActiveJob::TestCase
  setup do
    @org = organizations(:default)
    @provider = Ai::FakeEmbeddingProvider.new
    @model = @provider.model_id
    Product.where(org_id: @org.id).destroy_all

    @synced = create_product("Synced Kurta")
    @missing = create_product("Missing Kurta")
    @stale = create_product("Stale Kurta")
    @old_model = create_product("Old Model Kurta")
    @inactive = create_product("Inactive Kurta")

    embed(@synced, model: @model)
    embed(@stale, model: @model)
    @stale.update_columns(embedding_source_hash: "0" * 64)
    embed(@old_model, model: "some-older-model")
    embed(@inactive, model: @model)
    @inactive.update_columns(status: "inactive")
    clear_enqueued_jobs
  end

  test "queues the products whose vector is missing, stale or from another model, and no others" do
    Ai::EmbeddingProvider.with_provider(@provider) { EmbeddingFreshnessJob.perform_now }

    queued = enqueued_jobs.select { |job| job["job_class"] == "GenerateProductEmbeddingJob" }.map { |job| job["arguments"].first }
    assert_equal [@missing.id, @stale.id, @old_model.id].sort, queued.sort
  end

  test "logs what it found so unnoticed drift shows up in monitoring" do
    output = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(output)
    Ai::EmbeddingProvider.with_provider(@provider) { EmbeddingFreshnessJob.perform_now }

    assert_match(/\[EmbeddingFreshnessJob\] active=4 synced=1 missing=1 stale=1 other_model=1 queued=3/, output.string)
  ensure
    Rails.logger = original
  end

  test "queues no more than the limit in one run, the rest on the next" do
    Ai::EmbeddingProvider.with_provider(@provider) { EmbeddingFreshnessJob.perform_now(limit: 2) }

    assert_equal(2, enqueued_jobs.count { |job| job["job_class"] == "GenerateProductEmbeddingJob" })
  end

  test "does nothing when the assistant is switched off" do
    Ai.stub(:enabled?, false) { EmbeddingFreshnessJob.perform_now }

    assert_empty enqueued_jobs
  end

  private

  def create_product(name)
    Product.create!(
      name: name, description: "Cotton kurta.", status: "active", organization: @org, category: categories(:clothing),
      variants_attributes: [{ name: "M", sku: "SKU-#{SecureRandom.hex(4)}", price: 10, stock: 5, is_active: true }]
    )
  end

  def embed(product, model:)
    product.update_columns(
      embedding: Array.new(384) { 0.1 }, embedding_source_hash: product.calculate_embedding_source_hash,
      embedding_model: model, embedded_at: Time.current
    )
  end
end
