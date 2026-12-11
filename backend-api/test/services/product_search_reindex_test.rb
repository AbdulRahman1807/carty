# frozen_string_literal: true

require "test_helper"

# F43: the search index can't silently drift from the catalogue (an hourly job finds missing,
# out-of-date and leftover documents and queues their sync), and a rebuild never takes search
# down (it builds a new collection and moves the alias that search reads through).
class ProductSearchReindexTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  # An in-memory Typesense: collections hold documents by id; an alias names a collection.
  class FakeTypesense
    attr_reader :collections_by_name, :alias_targets
    attr_accessor :fail_import

    def initialize
      @collections_by_name = {}
      @alias_targets = {}
    end

    def collections = Collections.new(self)
    def aliases = Aliases.new(self)

    def resolve(name)
      collections_by_name[alias_targets.fetch(name, name)]
    end

    Collections = Struct.new(:server) do
      def create(schema)
        raise Typesense::Error::ObjectAlreadyExists, "exists" if server.collections_by_name.key?(schema[:name])

        server.collections_by_name[schema[:name]] = { schema: schema, docs: {} }
      end

      def [](name) = Collection.new(server, name)
    end

    Collection = Struct.new(:server, :name) do
      def stored
        server.resolve(name) || raise(Typesense::Error::ObjectNotFound, "Not Found")
      end

      def retrieve = stored[:schema]

      def delete
        raise Typesense::Error::ObjectNotFound, "Not Found" unless server.collections_by_name.delete(name)
      end

      def documents = Documents.new(server, self)
    end

    Documents = Struct.new(:server, :collection) do
      def import(docs, _options = {})
        raise Typesense::Error::ServerError, "import failed" if server.fail_import

        docs.each { |doc| collection.stored[:docs][doc[:id]] = doc.stringify_keys }
        docs.map { { "success" => true } }
      end

      def upsert(doc) = collection.stored[:docs][doc[:id]] = doc.stringify_keys

      def [](id) = Document.new(collection, id)

      def export(_options = {}) = collection.stored[:docs].values.map { |doc| JSON.dump(doc) }.join("\n")
    end

    Document = Struct.new(:collection, :id) do
      def delete
        raise Typesense::Error::ObjectNotFound, "Not Found" unless collection.stored[:docs].delete(id)
      end
    end

    Aliases = Struct.new(:server) do
      def upsert(name, mapping)
        raise Typesense::Error::RequestMalformed, "a collection has that name" if server.collections_by_name.key?(name)

        server.alias_targets[name] = mapping.with_indifferent_access[:collection_name]
      end

      def [](name) = Alias.new(server, name)
    end

    Alias = Struct.new(:server, :name) do
      def retrieve
        target = server.alias_targets[name] || raise(Typesense::Error::ObjectNotFound, "Not Found")
        { "name" => name, "collection_name" => target }
      end
    end
  end

  setup do
    @server = FakeTypesense.new
    ProductSearchIndex.client = @server
    ProductSearchIndex.unavailable_until = nil
    @alias = ProductSearchIndex.collection_name
  end

  teardown do
    ProductSearchIndex.client = nil
    ProductSearchIndex.unavailable_until = nil
  end

  def live_docs = @server.resolve(@alias)[:docs]

  test "a rebuild fills a new collection, moves the alias to it and drops the old one" do
    ProductSearchIndex.reindex!
    first = @server.alias_targets.fetch(@alias)
    assert_equal Product.count, live_docs.size

    travel 1.minute do
      ProductSearchIndex.reindex!
    end
    second = @server.alias_targets.fetch(@alias)
    assert_not_equal first, second
    assert_equal [second], @server.collections_by_name.keys
    assert_equal Product.count, live_docs.size
  end

  test "the first rebuild after this change replaces the collection that has the alias's name" do
    @server.collections.create(ProductSearchIndex.schema.merge(name: @alias))
    @server.collections[@alias].documents.upsert({ id: "1", name: "old" })

    ProductSearchIndex.reindex!

    assert_not_equal @alias, @server.alias_targets.fetch(@alias)
    assert_equal [@server.alias_targets.fetch(@alias)], @server.collections_by_name.keys
    assert_equal Product.count, live_docs.size
  end

  test "a rebuild that fails leaves search on the index it had, and removes the half-built one" do
    ProductSearchIndex.reindex!
    live = @server.alias_targets.fetch(@alias)
    @server.fail_import = true

    travel 1.minute do
      assert_raises(Typesense::Error::ServerError) { ProductSearchIndex.reindex! }
    end
    assert_equal live, @server.alias_targets.fetch(@alias)
    assert_equal [live], @server.collections_by_name.keys
  end

  test "each document records when its product was indexed, to the millisecond" do
    product = products(:tshirt)
    assert_equal (product.updated_at.to_f * 1000).to_i, ProductSearchIndex.document_for(product)[:indexed_at]
  end

  test "the hourly check queues a sync for products missing, out of date or gone from the index" do
    renamed = Product.create!(name: "Linen Shirt", status: "active", organization: organizations(:default), category: categories(:clothing),
                              variants_attributes: [{ name: "One", sku: "LINEN-#{SecureRandom.hex(4)}", price: 1000, stock: 5 }])
    ProductSearchIndex.reindex!
    missing = products(:tshirt)
    live_docs.delete(missing.id.to_s)
    travel 1.second do
      renamed.update!(name: "#{renamed.name} renamed")
    end
    live_docs["999999"] = { "id" => "999999", "indexed_at" => 1 }
    clear_enqueued_jobs

    assert_enqueued_jobs 3, only: SyncProductSearchIndexJob do
      ProductSearchReconcileJob.perform_now
    end
    queued = enqueued_jobs.select { |job| job[:job] == SyncProductSearchIndexJob }.map { |job| job[:args].first }
    assert_equal [missing.id, renamed.id, 999_999].sort, queued.sort
  end

  test "an index in step queues nothing" do
    ProductSearchIndex.reindex!
    assert_no_enqueued_jobs { ProductSearchReconcileJob.perform_now }
  end

  test "the check queues at most its limit per run" do
    ProductSearchIndex.reindex!
    live_docs.clear
    assert_enqueued_jobs 1, only: SyncProductSearchIndexJob do
      ProductSearchReconcileJob.perform_now(limit: 1)
    end
  end

  test "with no index yet, the check leaves it for search:reindex" do
    assert_no_enqueued_jobs { assert_nothing_raised { ProductSearchReconcileJob.perform_now } }
  end

  test "the check runs every hour" do
    entry = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true).dig("production", "product_search_reconcile")
    assert_equal "ProductSearchReconcileJob", entry["class"]
    assert_equal "every hour", entry["schedule"]
  end
end
