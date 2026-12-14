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
        return Thread.current[THREAD_KEY] if Thread.current[THREAD_KEY]
        # The shared instance was built from the process's settings, not a block's overrides.
        return default_provider if ::Ai.configuration_overridden?

        @singleton_provider ||= default_provider
      end

      # Factory method to construct explicit provider instances.
      def build(provider_name = nil, **overrides)
        provider = (provider_name || ::Ai.configuration.embedding_provider).to_s.strip.downcase

        case provider
        when "local"
          require_relative "local_embedding_provider"
          LocalEmbeddingProvider.new(**overrides)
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

    # The vector size every provider returns: the products.embedding column's (384).
    def dimensions
      ::Ai::Configuration::DEFAULT_EMBEDDING_DIMENSIONS
    end

    # The cosine distance beyond which a product isn't a relevant match for a query. It belongs to
    # the model, since each model spreads its similarities differently, and is calibrated on the
    # retrieval benchmark (script/rag_holdout_benchmark.rb).
    DEFAULT_MAX_RELEVANT_DISTANCE = 0.48

    def max_relevant_distance
      DEFAULT_MAX_RELEVANT_DISTANCE
    end

    # Must return an Array of Floats matching #dimensions; raises Ai::EmbeddingError subclasses.
    # input_type: :query for what a shopper searched for, :document for a product being indexed.
    # Some models (E5) embed the two differently; others ignore it.
    def generate_embedding(text, input_type: :query)
      raise NotImplementedError, "#{self.class.name} must implement #generate_embedding(text, input_type:)"
    end
  end
end
