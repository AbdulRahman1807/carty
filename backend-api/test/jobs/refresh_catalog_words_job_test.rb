# frozen_string_literal: true

require "test_helper"

class RefreshCatalogWordsJobTest < ActiveJob::TestCase
  setup do
    @org = Organization.create!(name: "Words Store", slug: "words-#{SecureRandom.hex(4)}")
    @category = Category.create!(name: "Clothing", org_id: @org.id)
    @product = add_product("Waxed Cotton Jacket")
    clear_enqueued_jobs
    CatalogWord.where(org_id: @org.id).delete_all
  end

  test "rebuilds one store's words" do
    RefreshCatalogWordsJob.perform_now(@org.id)

    assert_equal 1, CatalogWord.find_by(org_id: @org.id, word: "jacket").nentry
  end

  test "with no store, queues a refresh for every store with active products and no other" do
    quiet = Organization.create!(name: "Quiet Store", slug: "quiet-#{SecureRandom.hex(4)}")
    Product.where(org_id: Organization.where.not(id: @org.id).select(:id)).update_all(status: "archived")

    RefreshCatalogWordsJob.perform_now

    queued = enqueued_jobs.select { |job| job["job_class"] == "RefreshCatalogWordsJob" }.map { |job| job["arguments"].first }
    assert_equal [@org.id], queued
    assert_not_includes queued, quiet.id
  end

  test "does nothing while the assistant is off" do
    Ai.with_enabled(false) { RefreshCatalogWordsJob.perform_now(@org.id) }

    assert_equal 0, CatalogWord.where(org_id: @org.id).count
  end

  test "a product change queues one refresh a minute later, however many changes follow" do
    with_cache do
      add_product("Linen Shirt")
      @product.update!(name: "Waxed Cotton Parka")

      jobs = enqueued_jobs.select { |job| job["job_class"] == "RefreshCatalogWordsJob" }
      assert_equal 1, jobs.size
      assert_equal [@org.id], jobs.first["arguments"]
      assert_in_delta 1.minute.from_now.to_f, jobs.first["scheduled_at"].to_time.to_f, 5
    end
  end

  test "changes that leave names, statuses and search terms alone queue nothing" do
    with_cache do
      @product.update!(description: "A heavier coat")

      assert_empty(enqueued_jobs.select { |job| job["job_class"] == "RefreshCatalogWordsJob" })
    end
  end

  test "queues nothing while the assistant is off" do
    with_cache do
      Ai.with_enabled(false) { add_product("Linen Shirt") }

      assert_empty(enqueued_jobs.select { |job| job["job_class"] == "RefreshCatalogWordsJob" })
    end
  end

  private

  def with_cache
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rails.cache = original
  end

  def add_product(name)
    Product.create!(organization: @org, category: @category, name: name, status: "active",
                    variants_attributes: [{ name: "Standard", sku: "WORDS-#{SecureRandom.hex(4)}", price: 100, stock: 1, is_active: true }])
  end
end
