# frozen_string_literal: true

namespace :ai do
  namespace :chat do
    desc "Run the shopping assistant's evaluation set with the configured model (spends real model calls; needs LIVE_LLM_EVAL=1)"
    task eval: :environment do
      unless ENV["LIVE_LLM_EVAL"] == "1"
        abort "This sends every case to the configured model (#{Ai.configuration.llm_provider}) and costs real calls. " \
              "Run it with LIVE_LLM_EVAL=1. ONLY=id1,id2 runs some cases; PAUSE=1 waits that many seconds between cases."
      end

      outcomes = Ai::ChatEvaluation.new(only: ENV["ONLY"].to_s.split(","), pause: ENV.fetch("PAUSE", 0).to_f).call
      puts "Model: #{Ai.configuration.llm_model} (#{Ai.configuration.llm_provider}); embeddings: #{Ai.configuration.embedding_model}"
      outcomes.each do |outcome|
        status = outcome.passed? ? "PASS" : "FAIL"
        puts format("%-4s %-22s %5.1fs  %s", status, outcome.id, outcome.seconds, outcome.message_in)
        next if outcome.passed? && ENV["VERBOSE"] != "1"

        puts "       error: #{outcome.error}" if outcome.error
        puts "       intent: #{outcome.intent}  products: #{outcome.products.inspect}" unless outcome.error
        puts "       reply: #{outcome.reply}" unless outcome.error
        outcome.failures.each { |failure| puts "       - #{failure}" }
      end
      failed = outcomes.reject(&:passed?)
      puts "\n#{outcomes.size - failed.size}/#{outcomes.size} passed"
      exit 1 if failed.any?
    end
  end
end
