# frozen_string_literal: true

require "test_helper"

# Typesense search with a stand-in client: what is asked of the server, how its answer is used,
# and the Postgres fallback when it fails.
class ProductSearchIndexTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  # Records calls and answers searches with the given ids; raises `error` when set.
  class FakeClient
    attr_reader :searches, :upserts, :deletes, :created
    attr_accessor :hits, :error, :collection_missing

    def initialize
      @searches = []
      @upserts = []
      @deletes = []
      @created = []
      @hits = []
    end

    def collections = self
    def [](_name) = self
    def documents = self

    def create(schema)
      @collection_missing = false
      @created << schema
    end

    def search(params)
      raise error if error

      @searches << params
      page = hits.each_slice(params[:per_page]).to_a[params[:page] - 1] || []
      { "found" => hits.size, "hits" => page.map { |id| { "document" => { "id" => id.to_s } } } }
    end

    def upsert(document)
      raise Typesense::Error::ObjectNotFound, "Not Found" if collection_missing

      @upserts << document
    end

    def delete
      @deletes << :document
    end
  end

  setup do
    @org = organizations(:default)
    @shirt = products(:tshirt)
    @client = FakeClient.new
    ProductSearchIndex.client = @client
    ProductSearchIndex.unavailable_until = nil
  end

  teardown do
    ProductSearchIndex.client = nil
    ProductSearchIndex.unavailable_until = nil
  end

  test "is off in tests unless a client is given" do
    ProductSearchIndex.client = nil
    assert_not ProductSearchIndex.enabled?
    assert_nil ProductSearchIndex.search_ids("tee", org_id: @org.id)
  end

  test "searches the store's products with the given statuses and returns ids best match first" do
    @client.hits = [5, 2, 9]

    assert_equal [5, 2, 9], ProductSearchIndex.search_ids("sirt", org_id: @org.id, statuses: ["active"])
    params = @client.searches.last
    assert_equal "sirt", params[:q]
    assert_equal "org_id:=#{@org.id} && status:=[`active`]", params[:filter_by]
    assert_equal "name,search_terms,description", params[:query_by]
  end

  test "pages through Typesense up to the limit" do
    @client.hits = (1..600).to_a

    assert_equal (1..600).to_a, ProductSearchIndex.search_ids("tee", org_id: @org.id)
    assert_equal 3, @client.searches.size
    assert_equal 10, ProductSearchIndex.search_ids("tee", org_id: @org.id, limit: 10).size
  end

  test "a typo finds the product through the index, best match first" do
    other = Product.create!(name: "Plain Mug", status: "active", org_id: @org.id, category: @shirt.category,
                            variants_attributes: [{ name: "Default", sku: "MUG-1", price: 5, stock: 3, is_active: true }])
    @client.hits = [other.id, @shirt.id]

    names = ProductSearchQuery.new(Product.all, { search: "tea" }, current_store: @org).call.map(&:name)
    assert_equal [other.name, @shirt.name], names
  end

  test "a chosen sort wins over relevance" do
    @client.hits = [@shirt.id]

    result = ProductSearchQuery.new(Product.all, { search: "tea", sort: "name_asc" }, current_store: @org).call
    assert_equal [@shirt.id], result.map(&:id)
    assert_no_match(/array_position/, result.to_sql)
  end

  test "autocomplete uses the index" do
    @client.hits = [@shirt.id]

    assert_equal [@shirt.id], ProductSearchQuery.autocomplete("tea", current_store: @org).map(&:id)
    assert_equal "org_id:=#{@org.id} && status:=[`active`]", @client.searches.last[:filter_by]
  end

  test "falls back to the Postgres search when Typesense fails, and skips it for a while" do
    @client.error = Faraday::ConnectionFailed.new("down")

    names = ProductSearchQuery.new(Product.all, { search: @shirt.name }, current_store: @org).call.map(&:name)
    assert_includes names, @shirt.name

    @client.error = nil
    assert_nil ProductSearchIndex.search_ids("tee", org_id: @org.id)
    assert_empty @client.searches
  end

  test "falls back when the index doesn't exist yet" do
    @client.error = Typesense::Error::ObjectNotFound.new("Not Found")

    assert_nil ProductSearchIndex.search_ids("tee", org_id: @org.id)
  end

  test "the sync job writes the product" do
    SyncProductSearchIndexJob.perform_now(@shirt.id)

    doc = @client.upserts.last
    assert_equal @shirt.id.to_s, doc[:id]
    assert_equal @org.id, doc[:org_id]
    assert_equal @shirt.name, doc[:name]
  end

  test "the sync job leaves a missing index for search:reindex to build" do
    @client.collection_missing = true

    SyncProductSearchIndexJob.perform_now(@shirt.id)

    assert_empty @client.created
    assert_empty @client.upserts
  end

  test "the sync job removes a product that is gone" do
    SyncProductSearchIndexJob.perform_now(0)

    assert_empty @client.upserts
    assert_equal [:document], @client.deletes
  end

  test "renaming a product queues a sync" do
    assert_enqueued_with(job: SyncProductSearchIndexJob, args: [@shirt.id]) do
      @shirt.update!(name: "Classic Tee Shirt")
    end
  end
end
