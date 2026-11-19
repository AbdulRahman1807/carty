# frozen_string_literal: true

require "test_helper"
require "rake"

class AiEmbeddingsRakeTest < ActiveJob::TestCase
  setup do
    @org = organizations(:default)
    @category = categories(:clothing)

    # Load rake tasks if not already loaded
    Rake.application.rake_require("tasks/ai_embeddings") if Rake::Task.tasks.none? { |t| t.name == "ai:embeddings:backfill" }
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)

    # Re-enable tasks between runs
    Rake::Task["ai:embeddings:status"].reenable
    Rake::Task["ai:embeddings:backfill"].reenable

    # Clean test products to ensure controlled assertions
    Product.where("name LIKE ?", "Rake Test%").destroy_all

    @p_1 = Product.create!(
      name: "Rake Test Product Alpha",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Alpha", sku: "RK-ALP-01", price: 10, stock: 5 }]
    )

    @p_2 = Product.create!(
      name: "Rake Test Product Beta",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Beta", sku: "RK-BET-01", price: 20, stock: 5 }]
    )
  end

  teardown do
    # Clear any residual ENV vars
    %w[DRY_RUN LIMIT BATCH_SIZE FORCE ALL].each { |k| ENV.delete(k) }
  end

  test "ai:embeddings:status task executes successfully and outputs coverage metrics" do
    out, _err = capture_io do
      Rake::Task["ai:embeddings:status"].invoke
    end

    assert_match(/Carty AI Product Embeddings Status/i, out)
    assert_match(/Total active products:/i, out)
    assert_match(/Synced embeddings:/i, out)
    assert_match(/Missing embeddings:/i, out)
  end

  test "ai:embeddings:backfill with DRY_RUN=true does not enqueue any background jobs" do
    ENV["DRY_RUN"] = "true"
    ENV["LIMIT"] = "10"

    assert_no_enqueued_jobs(only: GenerateProductEmbeddingJob) do
      out, _err = capture_io do
        Rake::Task["ai:embeddings:backfill"].invoke
      end

      assert_match(/DRY RUN/i, out)
      assert_match(/Would enqueue Product/i, out)
    end
  end

  test "ai:embeddings:backfill with LIMIT caps the number of enqueued jobs" do
    ENV["LIMIT"] = "1"
    ENV["DRY_RUN"] = "false"

    assert_enqueued_jobs 1, only: GenerateProductEmbeddingJob do
      out, _err = capture_io do
        Rake::Task["ai:embeddings:backfill"].invoke
      end

      assert_match(/Limit:\s+1/i, out)
      assert_match(/Jobs queued:\s+1/i, out)
    end
  end

  test "ai:embeddings:backfill skips already synced products" do
    # Mark @p1 as synced
    @p_1.update_columns(
      embedding: Array.new(384) { 0.1 },
      embedding_source_hash: @p_1.calculate_embedding_source_hash,
      embedded_at: Time.current
    )

    ENV["ALL"] = "true"
    ENV["DRY_RUN"] = "true"

    out, _err = capture_io do
      Rake::Task["ai:embeddings:backfill"].invoke
    end

    assert_match(/Already synced:/i, out)
  end
end
