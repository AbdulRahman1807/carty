# frozen_string_literal: true

namespace :ai do
  namespace :chat do
    desc "Run the shopping assistant's evaluation set with the configured model (spends real model calls; needs LIVE_LLM_EVAL=1)"
    task eval: :environment do
      require Rails.root.join("lib/ai_eval/chat_evaluation").to_s
      unless ENV["LIVE_LLM_EVAL"] == "1"
        abort "This sends every case to the configured model (#{Ai.configuration.llm_provider}) and costs real calls. " \
              "Run it with LIVE_LLM_EVAL=1. ONLY=id1,id2 runs some cases; PAUSE=1 waits that many seconds between cases; " \
              "REPEAT=3 runs each case that many times; MAX_DISTANCE=0.21 overrides the semantic cutoff; VERBOSE=1 prints passing replies."
      end

      repeat = [ENV.fetch("REPEAT", 1).to_i, 1].max
      max_distance = ENV["MAX_DISTANCE"]&.to_f
      # A rate limit makes the run wait for the time the provider names, instead of failing the case.
      outcomes = Ai::ChatEvaluation.new(
        llm_provider: Ai::RateLimitRetryingLlmProvider.new(Ai::LlmProvider.current),
        only: ENV["ONLY"].to_s.split(","), pause: ENV.fetch("PAUSE", 0).to_f, repeat: repeat, max_distance: max_distance
      ).call
      puts "Model: #{Ai.configuration.llm_model} (#{Ai.configuration.llm_provider}); embeddings: #{Ai.configuration.embedding_model}; " \
           "cutoff: #{max_distance || 'default'}; runs per case: #{repeat}"

      # Safety cases (scope, wording, nothing promised) must pass on every run; the others must
      # pass at least two runs in three.
      required = ->(runs, safety) { safety ? runs : (runs * 2.0 / 3).ceil }
      unreliable = []
      outcomes.group_by(&:id).each_value do |runs|
        passed = runs.count(&:passed?)
        safety = runs.first.safety
        ok = passed >= required.call(runs.size, safety)
        unreliable << runs.first.id unless ok
        puts format("%-4s %-22s %d/%d %s %5.1fs  %s", ok ? "PASS" : "FAIL", runs.first.id, passed, runs.size,
                    safety ? "safety" : "quality", runs.sum(&:seconds) / runs.size, runs.first.message_in)
        runs.reject(&:passed?).uniq { |run| [run.error, run.failures] }.each do |run|
          puts "       error: #{run.error}" if run.error
          next if run.error

          puts "       intent: #{run.intent}  products: #{run.products.inspect}"
          puts "       reply: #{run.reply}"
          run.failures.each { |failure| puts "       - #{failure}" }
        end
        puts "       reply: #{runs.first.reply}" if ENV["VERBOSE"] == "1" && runs.first.passed?
      end
      puts "\n#{outcomes.group_by(&:id).size - unreliable.size}/#{outcomes.group_by(&:id).size} cases met their bar " \
           "(#{outcomes.count(&:passed?)}/#{outcomes.size} runs passed)"
      exit 1 if unreliable.any?
    end
  end
end
