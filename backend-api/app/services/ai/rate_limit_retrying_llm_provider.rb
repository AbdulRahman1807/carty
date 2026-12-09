# frozen_string_literal: true

require_relative "llm_provider"

module Ai
  # Wraps a language model for evaluation runs, which are slow on purpose: when the provider says
  # to wait (HTTP 429 with a retry-after), wait that long and ask again instead of failing the run.
  # Gives up after `retries` waits. Not for serving shoppers, who shouldn't wait minutes for an answer.
  class RateLimitRetryingLlmProvider < LlmProvider
    DEFAULT_RETRIES = 6
    FALLBACK_WAIT = 60

    def initialize(provider, retries: DEFAULT_RETRIES)
      super()
      @provider = provider
      @retries = retries
    end

    delegate :model_id, to: :@provider

    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      attempts = 0
      begin
        @provider.chat_completion(messages: messages, response_format: response_format, max_tokens: max_tokens, temperature: temperature)
      rescue RateLimitError => e
        attempts += 1
        raise if attempts > @retries

        sleep((e.retry_after || FALLBACK_WAIT) + 2)
        retry
      end
    end
  end
end
