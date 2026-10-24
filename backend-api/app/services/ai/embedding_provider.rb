# frozen_string_literal: true

require_relative "errors"
require_relative "configuration"

module Ai
  class EmbeddingProvider
    THREAD_KEY = :_ai_embedding_provider_override

    class << self
      # Returns the currently configured embedding provider instance.
      # Thread-local overrides take precedence over the singleton provider.
      def current
        Thread.current[THREAD_KEY] || (@singleton_provider ||= default_provider)
      end

      # Factory method to construct explicit provider instances.
      def build(provider_name = nil, **overrides)
        provider = (provider_name || ::Ai.configuration.embedding_provider).to_s.strip.downcase

        case provider
        when "openai"
          require_relative "openai_embedding_provider"
          OpenaiEmbeddingProvider.new(**overrides)
        when "dev"
          require_relative "dev_embedding_provider"
          DevEmbeddingProvider.new(**overrides)
        when "fake"
          require_relative "fake_embedding_provider"
          FakeEmbeddingProvider.new(**overrides)
        else
          raise ConfigurationError, "Unknown embedding provider: '#{provider}'"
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

      def reset_thread_override!
        Thread.current[THREAD_KEY] = nil
      end

      def key_configured?
        ::Ai.configuration.embedding_api_key.present?
      end

      private

      def default_provider
        ::Ai.configuration.send(:validate_embedding_configuration!)
        build(::Ai.configuration.embedding_provider)
      end
    end

    # Abstract method: must return a string representing the embedding model name.
    def model_id
      raise NotImplementedError, "#{self.class.name} must implement #model_id"
    end

    # Abstract method: must return the integer dimension count (e.g. 1536).
    def dimensions
      1536
    end

    # Abstract method: must return an Array of Floats matching the provider's dimensions.
    # Raises subclasses of Ai::EmbeddingError on failure.
    def generate_embedding(text)
      raise NotImplementedError, "#{self.class.name} must implement #generate_embedding(text)"
    end
  end
end
