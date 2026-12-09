# frozen_string_literal: true

# Typo-tolerant product search on a self-hosted Typesense server: "jans" finds jeans, "sirt"
# finds shirts. Typesense returns matching product ids in relevance order; Postgres still applies
# every other filter, sort and page. When Typesense is not configured or can't be reached, search
# returns nil and callers use the Postgres search instead.
#
# Products are kept in step by SyncProductSearchIndexJob; `bin/rails search:reindex` rebuilds
# the whole index (run it after first setting Typesense up).
module ProductSearchIndex
  # Typesense returns at most 250 hits a page; past MAX_RESULTS the rest are left out.
  PAGE_SIZE = 250
  MAX_RESULTS = 1000
  DESCRIPTION_LIMIT = 2000
  # After a failed search, go straight to Postgres for this long instead of waiting on Typesense
  # again for every request.
  RETRY_AFTER = 30.seconds

  class << self
    attr_writer :client, :unavailable_until, :collection_name

    # Off in tests unless TYPESENSE_ENABLED_IN_TEST is set, so the suite never needs the server.
    def enabled?
      return true if @client
      return false if Rails.env.test? && ENV["TYPESENSE_ENABLED_IN_TEST"].blank?

      ENV["TYPESENSE_HOST"].present? && ENV["TYPESENSE_API_KEY"].present?
    end

    def client
      @client ||= Typesense::Client.new(
        nodes: [{
          host: ENV.fetch("TYPESENSE_HOST"),
          port: ENV.fetch("TYPESENSE_PORT", "8108").to_i,
          protocol: ENV.fetch("TYPESENSE_PROTOCOL", "http"),
        }],
        api_key: ENV.fetch("TYPESENSE_API_KEY"),
        connection_timeout_seconds: 2,
        num_retries: 1,
        retry_interval_seconds: 0.1,
        logger: Rails.logger,
        log_level: Logger::WARN
      )
    end

    def collection_name
      @collection_name || "products_#{Rails.env}"
    end

    def schema
      {
        name: collection_name,
        # "T-Shirt" is indexed as "t" and "shirt", so "shirt" finds it.
        token_separators: ["-", "/"],
        fields: [
          { name: "org_id", type: "int64" },
          { name: "status", type: "string", facet: true },
          { name: "name", type: "string" },
          { name: "search_terms", type: "string", optional: true },
          { name: "description", type: "string", optional: true },
        ],
      }
    end

    # Matching product ids, best match first, or nil when Typesense can't answer.
    # statuses: the product statuses to include, or nil for all of them.
    def search_ids(query, org_id:, statuses: nil, limit: MAX_RESULTS)
      return nil unless enabled?
      return nil if @unavailable_until && Time.current < @unavailable_until

      filter = "org_id:=#{org_id.to_i}"
      filter += " && status:=[#{statuses.map { |s| "`#{s}`" }.join(',')}]" if statuses
      ids = []
      page = 1
      loop do
        per_page = [PAGE_SIZE, limit - ids.size].min
        result = documents.search(
          q: query,
          query_by: "name,search_terms,description",
          query_by_weights: "4,2,1",
          filter_by: filter,
          include_fields: "id",
          per_page: per_page,
          page: page
        )
        hits = result["hits"] || []
        ids.concat(hits.map { |hit| hit.dig("document", "id").to_i })
        break if hits.size < per_page || ids.size >= limit || ids.size >= result["found"].to_i

        page += 1
      end
      if ids.size >= limit
        Rails.logger.info("[ProductSearchIndex] #{query.inspect} matched more than #{limit} products; the rest are left out")
      end
      @unavailable_until = nil
      ids
    rescue StandardError => e
      @unavailable_until = RETRY_AFTER.from_now
      Rails.logger.warn("[ProductSearchIndex] search failed, using Postgres search for #{RETRY_AFTER.inspect}: #{e.class}: #{e.message}")
      nil
    end

    # Only `search:reindex` creates the index: one made here would hold this product alone, and
    # every search would answer from it instead of falling back to Postgres.
    def index(product)
      documents.upsert(document_for(product)) # rubocop:disable Rails/SkipsModelValidations -- Typesense API, not Active Record
    rescue Typesense::Error::ObjectNotFound
      Rails.logger.warn("[ProductSearchIndex] no index yet; run bin/rails search:reindex")
      nil
    end

    def delete(product_id)
      documents[product_id.to_s].delete
    rescue Typesense::Error::ObjectNotFound
      nil
    end

    # Drops and rebuilds the index from the database. Returns the number of products indexed.
    def reindex!
      begin
        client.collections[collection_name].delete
      rescue Typesense::Error::ObjectNotFound
        nil
      end
      create_collection
      count = 0
      Product.find_in_batches(batch_size: 500) do |batch|
        results = documents.import(batch.map { |product| document_for(product) }, action: "upsert")
        failed = results.reject { |r| r["success"] }
        raise "Typesense rejected #{failed.size} products: #{failed.first}" if failed.any?

        count += batch.size
      end
      count
    end

    def document_for(product)
      {
        id: product.id.to_s,
        org_id: product.org_id,
        status: product.status,
        name: product.name.to_s,
        search_terms: product.search_terms.to_s,
        description: ActionController::Base.helpers.strip_tags(product.description.to_s).squish.first(DESCRIPTION_LIMIT),
      }
    end

    private

    def documents
      client.collections[collection_name].documents
    end

    def create_collection
      client.collections.create(schema)
    rescue Typesense::Error::ObjectAlreadyExists
      nil
    end
  end
end
