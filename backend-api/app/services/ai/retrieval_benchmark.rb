# frozen_string_literal: true

require "yaml"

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

    def initialize(datasets: nil, modes: MODES.keys, max_distance: nil, provider: nil, limit: LIMIT)
      @datasets = Array(datasets).presence || self.class.dataset_names
      @modes = modes
      @max_distance = max_distance
      @provider = provider || EmbeddingProvider.current
      @limit = limit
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
        spec.fetch("queries").each { |query| rows.concat(run_query(spec["name"], org, query)) }
        raise ActiveRecord::Rollback
      end
      rows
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
        result = HybridRetrievalService.call(organization: org, query: text, filters: filters, limit: @limit,
                                             max_distance: @max_distance, provider: @provider, retrievers: MODES.fetch(mode))
        ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
        Row.new(dataset: dataset, id: query["id"], text: query["text"], type: query["type"], split: query["split"], mode: mode,
                ranked: result.success? ? result.products.map(&:name) : [], relevant: query["relevant"] || {}, ms: ms, nearest: nearest)
      end
    end

    # The distance to the store's nearest product: what a "is anything close enough?" gate sees.
    def nearest_distance(org, text, filters)
      hit = ProductRetrievalService.call(organization: org, query: text, filters: filters, limit: 1,
                                         max_distance: NO_CUTOFF, provider: @provider).hits.first
      hit&.cosine_distance
    end
  end
end
