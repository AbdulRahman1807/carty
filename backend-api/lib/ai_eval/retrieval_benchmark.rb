# frozen_string_literal: true

require "yaml"
require "zlib"
require_relative "eval_catalog"
require_relative "replay_llm_provider"

module Ai
  # Measures the retrieval stage on labelled datasets (lib/ai_eval/retrieval/*.yml), with no
  # language model involved, so it is free, repeatable and fast.
  #
  # Each dataset is a small store (products with descriptions, attributes and prices) and shopper
  # queries of known kinds (direct, attribute, typo, synonym, use case, price, Hinglish, and
  # things the store doesn't sell), each labelled with the products that answer it (grade 2 the
  # best answer, 1 an acceptable one). The labels were written before any run. Queries are split
  # into dev (what a change may be tuned on) and held_out (what is reported).
  #
  # The same queries run through each retrieval mode, so the benchmark is also an ablation:
  # keyword only, dense (embedding) only, and the hybrid that serves the shop. Reported:
  # Recall@10, Hit@3, MRR, nDCG@5 on answerable queries; for queries the store can't answer, how
  # often nothing is returned (abstention), and how good the nearest-product distance is as a
  # gate (AUROC); and per-query latency.
  class RetrievalBenchmark
    DATASET_DIR = Rails.root.join("lib/ai_eval/retrieval")
    MODES = { "keyword" => %i[sku keyword fuzzy collection], "dense" => %i[semantic], "hybrid" => nil }.freeze
    # Typesense, the storefront's search engine, as a keyword retriever: its ids in its own order,
    # then the store's filters applied in Postgres, as the storefront does. "typesense" is the
    # shipped storefront search (ProductSearchIndex.search_ids); "typesense_all" is a proposed
    # strict variant that additionally requires every query word.
    TYPESENSE_MODES = { "typesense" => nil, "typesense_all" => { drop_tokens_threshold: 0 } }.freeze
    # "chat" (or "chat@0.21", with that semantic cut-off) runs the question through the whole
    # assistant, answer model and ChatOutputGuard included, and ranks the products it recommends.
    CHAT_MODE = /\Achat(?:@(\d*\.?\d+))?\z/
    LIMIT = 10
    NO_CUTOFF = 2.0

    Row = Struct.new(:dataset, :id, :text, :type, :split, :mode, :ranked, :relevant, :ms, :nearest, keyword_init: true) do
      def answerable?
        relevant.any?
      end
    end

    def self.dataset_names
      Dir[DATASET_DIR.join("*.yml")].map { |path| File.basename(path, ".yml") }.sort
    end

    # splits: only these queries ("dev", "held_out"), or all. llm_provider: the answer model for
    # the "chat" modes (a ReplayLlmProvider, so runs are repeatable and cost nothing once recorded).
    def initialize(datasets: nil, modes: MODES.keys, max_distance: nil, provider: nil, limit: LIMIT, splits: nil, llm_provider: nil)
      @datasets = Array(datasets).presence || self.class.dataset_names
      @modes = modes
      @max_distance = max_distance
      @provider = provider || EmbeddingProvider.current
      @limit = limit
      @splits = Array(splits).map(&:to_s).presence
      @llm_provider = llm_provider
    end

    # All rows, one per dataset x query x mode.
    def call
      @datasets.flat_map { |name| run_dataset(YAML.safe_load_file(DATASET_DIR.join("#{name}.yml"))) }
    end

    private

    def run_dataset(spec)
      rows = []
      ActiveRecord::Base.transaction do
        org = Organization.create!(name: "Benchmark #{spec['name']}", slug: "bench-#{spec['name'].tr('_', '-')}-#{SecureRandom.hex(3)}")
        EvalCatalog.seed(org, spec.fetch("catalog"), @provider)
        warm_up(org, spec)
        @typesense_collection = index_in_typesense(org) if @modes.any? { |mode| mode.split("+").any? { |part| TYPESENSE_MODES.key?(part) } }
        if @llm_provider.respond_to?(:stable_ids=)
          @llm_provider.stable_ids = Product.where(org_id: org.id).pluck(:id, :name).to_h { |id, name| [id, Zlib.crc32("#{spec['name']}|#{name}")] }
        end
        queries = spec.fetch("queries")
        queries = queries.select { |query| @splits.include?(query["split"]) } if @splits
        queries.each { |query| rows.concat(run_query(spec["name"], org, query)) }
        raise ActiveRecord::Rollback
      end
      rows
    ensure
      drop_typesense_collection
    end

    def index_in_typesense(org)
      name = "bench_#{SecureRandom.hex(4)}"
      ProductSearchIndex.collection_name = name
      ProductSearchIndex.client.collections.create(ProductSearchIndex.schema.merge(name: name))
      docs = Product.where(org_id: org.id).map { |product| ProductSearchIndex.document_for(product) }
      failed = ProductSearchIndex.client.collections[name].documents.import(docs, action: "upsert").reject { |r| r["success"] }
      raise "Typesense rejected #{failed.size} products" if failed.any?

      name
    end

    def drop_typesense_collection
      ProductSearchIndex.collection_name = nil
      ProductSearchIndex.client.collections[@typesense_collection].delete if @typesense_collection
    rescue Typesense::Error::ObjectNotFound
      nil
    ensure
      @typesense_collection = nil
    end

    # Typesense's ranking of the store's products, filtered the way the storefront does.
    def typesense_names(org, text, filters, options)
      ids = options ? strict_typesense_ids(org, text, options) : ProductSearchIndex.search_ids(text, org_id: org.id, statuses: ["active"])
      raise "Typesense search failed" if ids.nil?

      allowed = ProductFilters.apply(Product.where(org_id: org.id, status: "active", id: ids), filters, org_id: org.id).index_by(&:id)
      ids.filter_map { |id| allowed[id]&.name }.first(@limit)
    end

    def strict_typesense_ids(org, text, options)
      hits = ProductSearchIndex.client.collections[@typesense_collection].documents.search(
        { q: text, query_by: "name,search_terms,description", query_by_weights: "4,2,1", filter_by: "org_id:=#{org.id} && status:=[`active`]",
          include_fields: "id", per_page: 250, }.merge(options)
      )["hits"]
      hits.map { |hit| hit.dig("document", "id").to_i }
    end

    # The first embedding loads the model; keep that out of the latencies.
    def warm_up(org, spec)
      HybridRetrievalService.call(organization: org, query: spec["queries"].first["text"], limit: 1, provider: @provider)
    end

    def run_query(dataset, org, query)
      interpreted = QueryInterpreter.call(message: query["text"], organization: org)
      text = interpreted.search_text.presence || query["text"]
      filters = interpreted.filters.merge((query["filters"] || {}).symbolize_keys)
      nearest = nearest_distance(org, text, filters)

      @modes.map do |mode|
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        ranked = mode.match?(CHAT_MODE) ? chat_names(mode, org, query) : ranked_names(mode, org, text, filters)
        ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
        Row.new(dataset: dataset, id: query["id"], text: query["text"], type: query["type"], split: query["split"], mode: mode,
                ranked: ranked, relevant: query["relevant"] || {}, ms: ms, nearest: nearest)
      end
    end

    # What the shopper would be shown: the products the assistant recommends for the question as
    # asked, with the question's own filters.
    def chat_names(mode, org, query)
      cutoff = mode[CHAT_MODE, 1]&.to_f || @max_distance
      result = ChatOrchestrationService.call(message: query["text"], organization: org, filters: query["filters"] || {}, max_distance: cutoff,
                                             llm_provider: @llm_provider, embedding_provider: @provider)
      raise "assistant failed on #{query['text'].inspect}: #{result.error}" unless result.success?

      result.products.map(&:name)
    end

    # A mode is one retrieval or several joined with "+" (Reciprocal Rank Fusion, as the shop does).
    def ranked_names(mode, org, text, filters)
      parts = mode.split("+")
      lists = parts.map { |part| single_mode_names(part, org, text, filters) }
      return lists.first if lists.one?

      scores = Hash.new(0.0)
      lists.each { |names| names.each_with_index { |name, i| scores[name] += 1.0 / (HybridRetrievalService::RRF_K + i + 1) } }
      scores.keys.sort_by { |name| [-scores[name], name] }.first(@limit)
    end

    def single_mode_names(mode, org, text, filters)
      return typesense_names(org, text, filters, TYPESENSE_MODES.fetch(mode)) if TYPESENSE_MODES.key?(mode)

      result = HybridRetrievalService.call(organization: org, query: text, filters: filters, limit: @limit,
                                           max_distance: @max_distance, provider: @provider, retrievers: MODES.fetch(mode))
      result.success? ? result.products.map(&:name) : []
    end

    # The distance to the store's nearest product: what a "is anything close enough?" gate sees.
    def nearest_distance(org, text, filters)
      hit = ProductRetrievalService.call(organization: org, query: text, filters: filters, limit: 1,
                                         max_distance: NO_CUTOFF, provider: @provider).hits.first
      hit&.cosine_distance
    end
  end
end
