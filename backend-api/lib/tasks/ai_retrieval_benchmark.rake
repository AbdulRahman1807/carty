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

      if ENV["OUT"].present?
        File.write(ENV["OUT"], JSON.pretty_generate(rows.map(&:to_h)))
        puts "\nSaved #{rows.size} rows to #{ENV['OUT']}"
      end

      if ENV["COMPARE"].present?
        before = JSON.parse(File.read(ENV["COMPARE"])).map { |h| Ai::RetrievalBenchmark::Row.new(**h.symbolize_keys) }
        baseline_mode = ENV.fetch("BASELINE_MODE", modes.last)
        puts "\n== paired change against #{ENV['COMPARE']} (after #{modes.last} minus before #{baseline_mode}, same queries, answerable only)"
        %w[dev held_out].each do |split|
          Ai::RetrievalReport.compare(before, rows, mode: modes.last, split: split, before_mode: baseline_mode).each do |measure, result|
            low, high = result[:ci] || [nil, nil]
            puts format("  %-8s %-7s n=%-3d change %+.3f  95%% CI [%+.3f, %+.3f]%s", split, measure, result[:n], result[:delta].to_f, low.to_f, high.to_f,
                        low && low > 0 ? "  (improvement)" : (high && high < 0 ? "  (regression)" : "  (not distinguishable from no change)"))
          end
        end
      end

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
