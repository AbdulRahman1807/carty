# frozen_string_literal: true

namespace :ai do
  namespace :retrieval do
    desc "Benchmark retrieval on the labelled datasets (no model calls): DATASETS=a,b MODES=keyword,dense,hybrid MAX_DISTANCE=0.19"
    task benchmark: :environment do
      require Rails.root.join("lib/ai_eval/retrieval_benchmark").to_s
      require Rails.root.join("lib/ai_eval/retrieval_report").to_s
      datasets = ENV["DATASETS"].to_s.split(",").presence
      modes = ENV.fetch("MODES", Ai::RetrievalBenchmark::MODES.keys.join(",")).split(",")
      max_distance = ENV["MAX_DISTANCE"]&.to_f
      provider = Ai::EmbeddingProvider.current
      llm = nil
      if modes.any? { |mode| mode.match?(Ai::RetrievalBenchmark::CHAT_MODE) }
        live = ENV["LIVE"] == "1" ? Ai::LlmProvider.current : nil
        llm = Ai::ReplayLlmProvider.new(path: ENV.fetch("ANSWERS", Ai::RetrievalBenchmark::DATASET_DIR.join("answers.json").to_s), live: live,
                                        pause: ENV.fetch("PAUSE", 0).to_f)
        puts "Answer model: #{llm.model_id}, #{llm.recorded_count} recorded answers#{live ? ', recording new ones (LIVE=1)' : ', replaying only'}"
      end
      rows = Ai::RetrievalBenchmark.new(datasets: datasets, modes: modes, max_distance: max_distance, provider: provider,
                                        splits: ENV["SPLITS"].to_s.split(",").presence, llm_provider: llm).call
      puts "Live answer-model calls this run: #{llm.live_calls.to_i}" if llm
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

        puts "\n== paired change in not-sold queries that got nothing back (after minus before; positive is better)"
        %w[dev held_out].each do |split|
          result = Ai::RetrievalReport.compare_abstention(before, rows, mode: modes.last, split: split, before_mode: baseline_mode)
          low, high = result[:ci] || [nil, nil]
          puts format("  %-8s n=%-3d change %+.3f  95%% CI [%+.3f, %+.3f]", split, result[:n], result[:delta].to_f, low.to_f, high.to_f)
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
