# frozen_string_literal: true

require_relative "errors"
require_relative "configuration"

module Ai
  # Abstract base class, factory, and injection container for LLM chat completion providers.
  class LlmProvider
    Response = Struct.new(:content, :raw_content, :model, :usage, keyword_init: true)
    THREAD_KEY = :_ai_llm_provider_override

    class << self
      # Returns the currently configured LLM provider instance.
      # Thread-local overrides take precedence over the singleton provider.
      def current
        return Thread.current[THREAD_KEY] if Thread.current[THREAD_KEY]
        # The shared instance was built from the process's settings, not a block's overrides.
        return default_provider if ::Ai.configuration_overridden?

        @singleton_provider ||= default_provider
      end

      # Factory method to construct explicit provider instances.
      def build(provider_name = nil, **overrides)
        provider = (provider_name || ::Ai.configuration.llm_provider).to_s.strip.downcase

        case provider
        when "openai"
          require_relative "openai_llm_provider"
          OpenaiLlmProvider.new(**overrides)
        when "groq"
          require_relative "groq_llm_provider"
          GroqLlmProvider.new(**overrides)
        when "dev"
          require_relative "dev_llm_provider"
          DevLlmProvider.new(**overrides)
        when "fake"
          require_relative "fake_llm_provider"
          FakeLlmProvider.new(**overrides)
        else
          raise ConfigurationError, "Unknown LLM provider: '#{provider}'"
        end
      end

      # Executes the given block using a thread-isolated provider (safe for concurrent tests).
      def with_provider(provider)
        old_provider = Thread.current[THREAD_KEY]
        Thread.current[THREAD_KEY] = provider
        yield
      ensure
        Thread.current[THREAD_KEY] = old_provider
      end

      # Resets current provider instances.
      def reset!
        Thread.current[THREAD_KEY] = nil
        @singleton_provider = nil
      end

      def key_configured?
        ::Ai.configuration.llm_api_key.present?
      end

      private

      def default_provider
        ::Ai.configuration.send(:validate_llm_configuration!)
        build(::Ai.configuration.llm_provider)
      end
    end

    # Abstract method: must return a string representing the LLM model name.
    def model_id
      raise NotImplementedError, "#{self.class.name} must implement #model_id"
    end

    # Abstract method: must return a CompletionResult or Response object.
    # Raises subclasses of Ai::EmbeddingError / Ai::ProviderError on failure.
    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      raise NotImplementedError, "#{self.class.name} must implement #chat_completion"
    end
  end
end
