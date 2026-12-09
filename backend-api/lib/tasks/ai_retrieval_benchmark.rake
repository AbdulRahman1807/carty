# frozen_string_literal: true

namespace :ai do
  namespace :retrieval do
    desc "Benchmark retrieval on the labelled datasets (no model calls): DATASETS=a,b MODES=keyword,dense,hybrid MAX_DISTANCE=0.19"
    task benchmark: :environment do
      datasets = ENV["DATASETS"].to_s.split(",").presence
      modes = ENV.fetch("MODES", Ai::RetrievalBenchmark::MODES.keys.join(",")).split(",")
      max_distance = ENV["MAX_DISTANCE"]&.to_f
      provider = Ai::EmbeddingProvider.current
      rows = Ai::RetrievalBenchmark.new(datasets: datasets, modes: modes, max_distance: max_distance, provider: provider).call
      puts "Embeddings: #{provider.model_id}; dense cutoff: #{max_distance || provider.max_relevant_distance}; " \
           "datasets: #{(datasets || Ai::RetrievalBenchmark.dataset_names).join(', ')}; queries: #{rows.map { |r| [r.dataset, r.id] }.uniq.size}"
      report = Ai::RetrievalReport.new(rows)
      puts report

      if ENV["MISSES"] == "1"
        puts "\n== held-out misses (hybrid): answerable queries without a labelled product in the top 3, and not-sold queries that returned something"
        rows.select { |r| r.mode == modes.last && r.split == "held_out" }.each do |r|
          top = r.ranked.first(3)
          bad = r.answerable? ? (top & r.relevant.keys).empty? : r.ranked.any?
          puts format("  %-14s %-9s %-42s %s", r.dataset, r.type, r.text.inspect, top.join(" | ")) if bad
        end
      end
    end
  end
end
