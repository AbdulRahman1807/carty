# frozen_string_literal: true

require_relative "errors"

module Ai
  THREAD_CONFIG_KEY = :_ai_thread_configuration_override
  THREAD_ENABLED_KEY = :_ai_thread_enabled_override

  # Centralized, independent, and validated configuration for AI services.
  # Enforces explicit separation between LLM and Embedding provider settings:
  # - LLM_PROVIDER, LLM_API_KEY, LLM_MODEL, LLM_API_BASE
  # - EMBEDDING_PROVIDER, EMBEDDING_API_KEY, EMBEDDING_MODEL, EMBEDDING_DIMENSIONS, EMBEDDING_API_BASE
  class Configuration
    SUPPORTED_LLM_PROVIDERS = %w[openai groq dev fake].freeze
    # local: an open-source model run inside the app (LocalEmbeddingProvider), the default.
    # dev and fake are deterministic stand-ins for tests and offline development.
    SUPPORTED_EMBEDDING_PROVIDERS = %w[local openai dev fake].freeze

    # Must match products.embedding (vector(384)).
    DEFAULT_EMBEDDING_DIMENSIONS = 384
    DEFAULT_LOCAL_EMBEDDING_MODEL = "intfloat/multilingual-e5-small"
    DEFAULT_OPENAI_EMBEDDING_MODEL = "text-embedding-3-small"
    DEFAULT_DEV_EMBEDDING_MODEL = "dev-keyword-v1"

    DEFAULT_OPENAI_LLM_MODEL = "gpt-4o-mini"
    DEFAULT_GROQ_LLM_MODEL = "openai/gpt-oss-120b"
    DEFAULT_DEV_LLM_MODEL = "dev-catalog-v1"

    attr_writer :ai_enabled
    attr_accessor :llm_provider,
                  :llm_api_key,
                  :llm_model,
                  :llm_api_base,
                  :llm_connect_timeout,
                  :llm_read_timeout,
                  :embedding_provider,
                  :embedding_api_key,
                  :embedding_model,
                  :embedding_api_base,
                  :embedding_dimensions,
                  :embedding_connect_timeout,
                  :embedding_read_timeout

    def ai_enabled
      override = Thread.current[::Ai::THREAD_ENABLED_KEY]
      return override unless override.nil?

      return @ai_enabled unless @ai_enabled.nil?

      ::Ai.env_enabled?
    end

    def ai_enabled=(value)
      raise FrozenError, "can't modify frozen Ai::Configuration" if frozen?

      @ai_enabled = value
    end

    def initialize
      load_from_environment!
    end

    def load_from_environment!
      @ai_enabled = nil
      raw_llm_provider = ENV["LLM_PROVIDER"].to_s.strip.downcase.presence
      raw_embedding_provider = ENV["EMBEDDING_PROVIDER"].to_s.strip.downcase.presence

      # Detect legacy or fallback environment keys if explicit LLM_PROVIDER is unset
      @llm_provider = raw_llm_provider || default_llm_provider_from_env
      @llm_api_key = resolve_llm_api_key
      @llm_model = ENV["LLM_MODEL"].presence || default_llm_model_for(@llm_provider)
      @llm_api_base = ENV["LLM_API_BASE"].presence || default_llm_api_base_for(@llm_provider)
      @llm_connect_timeout = (ENV["LLM_CONNECT_TIMEOUT"] || 5.0).to_f
      @llm_read_timeout = (ENV["LLM_READ_TIMEOUT"] || 15.0).to_f

      # Detect legacy or fallback environment keys if explicit EMBEDDING_PROVIDER is unset
      @embedding_provider = raw_embedding_provider || default_embedding_provider_from_env
      @embedding_api_key = resolve_embedding_api_key
      @embedding_model = ENV["EMBEDDING_MODEL"].presence || default_embedding_model_for(@embedding_provider)
      @embedding_api_base = ENV["EMBEDDING_API_BASE"].presence || default_embedding_api_base_for(@embedding_provider)
      @embedding_dimensions = (ENV["EMBEDDING_DIMENSIONS"].presence || DEFAULT_EMBEDDING_DIMENSIONS).to_i
      @embedding_connect_timeout = (ENV["EMBEDDING_CONNECT_TIMEOUT"] || 5.0).to_f
      @embedding_read_timeout = (ENV["EMBEDDING_READ_TIMEOUT"] || 15.0).to_f
    end

    def validate!
      validate_llm_configuration!
      validate_embedding_configuration!
      true
    end

    def freeze!
      validate!
      freeze
    end

    private

    def validate_llm_configuration!
      unless SUPPORTED_LLM_PROVIDERS.include?(@llm_provider)
        raise ConfigurationError,
              "Unsupported LLM_PROVIDER: '#{@llm_provider}'. Supported: #{SUPPORTED_LLM_PROVIDERS.join(', ')}"
      end

      if production_env? && %w[dev fake].include?(@llm_provider)
        raise ConfigurationError,
              "LLM_PROVIDER '#{@llm_provider}' is not permitted in production."
      end

      case @llm_provider
      when "openai"
        if @llm_api_key.blank?
          raise ConfigurationError, "LLM_API_KEY (or OPENAI_API_KEY) is missing for 'openai' LLM provider."
        end
        if @llm_api_key.start_with?("gsk_")
          raise ConfigurationError,
                "LLM_PROVIDER is configured as 'openai', but the provided key has a 'gsk_' prefix (Groq API key). " \
                "Set LLM_PROVIDER=groq or provide a valid OpenAI key starting with 'sk-'."
        end
      when "groq"
        if @llm_api_key.blank?
          raise ConfigurationError, "LLM_API_KEY (or GROQ_API_KEY) is missing for 'groq' LLM provider."
        end
      end
    end

    def validate_embedding_configuration!
      unless SUPPORTED_EMBEDDING_PROVIDERS.include?(@embedding_provider)
        raise ConfigurationError,
              "Unsupported EMBEDDING_PROVIDER: '#{@embedding_provider}'. Supported: #{SUPPORTED_EMBEDDING_PROVIDERS.join(', ')}"
      end

      if production_env? && %w[dev fake].include?(@embedding_provider)
        raise ConfigurationError,
              "EMBEDDING_PROVIDER '#{@embedding_provider}' is not permitted in production."
      end

      case @embedding_provider
      when "openai"
        if @embedding_api_key.blank?
          raise ConfigurationError, "EMBEDDING_API_KEY (or OPENAI_API_KEY) is missing for 'openai' embedding provider."
        end
        if @embedding_api_key.start_with?("gsk_")
          raise ConfigurationError,
                "EMBEDDING_PROVIDER is configured as 'openai', but the provided key has a 'gsk_' prefix (Groq API key). " \
                "Groq does not provide text-embedding-3-small embeddings. Provide an OpenAI key or configure EMBEDDING_PROVIDER=dev."
        end
      end

      if @embedding_dimensions != DEFAULT_EMBEDDING_DIMENSIONS
        raise ConfigurationError,
              "EMBEDDING_DIMENSIONS must be #{DEFAULT_EMBEDDING_DIMENSIONS} to match the database pgvector schema, got #{@embedding_dimensions}."
      end
    end

    def default_llm_provider_from_env
      return "openai" if production_env?

      # Explicit provider keys determine provider when explicit LLM_PROVIDER is unset
      if ENV["GROQ_API_KEY"].present?
        "groq"
      elsif ENV["OPENAI_API_KEY"].present? || credentials_openai_key.present?
        "openai"
      else
        "dev"
      end
    end

    # The local model unless EMBEDDING_PROVIDER says otherwise: it needs no key and costs
    # nothing, so it is the default in every environment.
    def default_embedding_provider_from_env
      "local"
    end

    def resolve_llm_api_key
      ENV["LLM_API_KEY"].presence ||
        case @llm_provider
        when "groq"
          ENV["GROQ_API_KEY"].presence || ENV["OPENAI_API_KEY"].presence
        when "openai"
          ENV["OPENAI_API_KEY"].presence || credentials_openai_key
        else
          ENV["OPENAI_API_KEY"].presence || credentials_openai_key
        end
    end

    def resolve_embedding_api_key
      ENV["EMBEDDING_API_KEY"].presence ||
        case @embedding_provider
        when "openai"
          ENV["OPENAI_API_KEY"].presence || credentials_openai_key
        else
          ENV["OPENAI_API_KEY"].presence || credentials_openai_key
        end
    end

    def default_llm_model_for(provider)
      case provider
      when "groq" then DEFAULT_GROQ_LLM_MODEL
      when "openai" then DEFAULT_OPENAI_LLM_MODEL
      when "dev" then DEFAULT_DEV_LLM_MODEL
      else "mock-llm-model"
      end
    end

    def default_llm_api_base_for(provider)
      case provider
      when "groq" then "https://api.groq.com/openai/v1"
      when "openai" then "https://api.openai.com/v1"
      else nil
      end
    end

    def default_embedding_model_for(provider)
      case provider
      when "local" then DEFAULT_LOCAL_EMBEDDING_MODEL
      when "openai" then DEFAULT_OPENAI_EMBEDDING_MODEL
      when "dev" then DEFAULT_DEV_EMBEDDING_MODEL
      else "mock-embedding-model"
      end
    end

    def default_embedding_api_base_for(provider)
      case provider
      when "openai" then "https://api.openai.com/v1"
      else nil
      end
    end

    def production_env?
      defined?(Rails) && Rails.respond_to?(:env) ? Rails.env.production? : (ENV["RAILS_ENV"] == "production")
    end

    def credentials_openai_key
      return nil unless defined?(Rails) && Rails.respond_to?(:application) && Rails.application.respond_to?(:credentials)

      Rails.application.credentials.dig(:openai, :api_key)
    end
  end

  class << self
    THREAD_CONFIG_KEY = :_ai_thread_configuration_override
    THREAD_ENABLED_KEY = :_ai_thread_enabled_override

    # Environment baseline check (without thread overrides)
    def env_enabled?
      val = ENV["AI_ENABLED"]
      if val.nil? || val.to_s.strip.empty?
        # Deliberate default: false in production and development (opt-in for auxiliary AI).
        # In test environment, defaults to true unless explicitly disabled so AI test suites run.
        defined?(Rails) && Rails.respond_to?(:env) && Rails.env.test?
      else
        val.to_s.strip.downcase.in?(%w[true 1 yes])
      end
    end

    # Effective AI enabled status. Checks thread override, thread configuration override,
    # and environment baseline.
    def enabled?
      override = Thread.current[THREAD_ENABLED_KEY]
      return override unless override.nil?

      if (thread_cfg = Thread.current[THREAD_CONFIG_KEY])
        return thread_cfg.ai_enabled
      end

      if @configuration && !@configuration.instance_variable_get(:@ai_enabled).nil?
        return @configuration.instance_variable_get(:@ai_enabled)
      end

      env_enabled?
    end

    # Sets a thread-local enabled override. Safe to call even when configuration is frozen
    # in production; does not mutate shared process state across threads or raise FrozenError.
    # Note: Application-wide production enablement requires setting AI_ENABLED in the environment
    # and restarting the container.
    def enabled=(value)
      Thread.current[THREAD_ENABLED_KEY] = value
    end

    # Executes the given block with a thread-isolated AI enabled status.
    # Restores prior outer override and configuration state even when an exception is raised,
    # and supports nested invocations safely without raising FrozenError.
    def with_enabled(value)
      old_override = Thread.current[THREAD_ENABLED_KEY]
      Thread.current[THREAD_ENABLED_KEY] = value
      yield
    ensure
      Thread.current[THREAD_ENABLED_KEY] = old_override
    end

    def configuration
      Thread.current[THREAD_CONFIG_KEY] || @configuration ||= Configuration.new
    end

    def configure
      raise ConfigurationError, "Cannot reconfigure Ai: configuration is frozen" if @configuration&.frozen?

      yield(configuration) if block_given?
    end

    def freeze!
      configuration.freeze!
    end

    def with_configuration(**overrides)
      cloned = configuration.dup
      overrides.each do |k, v|
        cloned.public_send("#{k}=", v)
      end
      cloned.validate!

      old_config = Thread.current[THREAD_CONFIG_KEY]
      Thread.current[THREAD_CONFIG_KEY] = cloned
      EmbeddingProvider.reset_thread_override! if defined?(EmbeddingProvider)
      LlmProvider.reset_thread_override! if defined?(LlmProvider)
      yield
    ensure
      Thread.current[THREAD_CONFIG_KEY] = old_config
      EmbeddingProvider.reset_thread_override! if defined?(EmbeddingProvider)
      LlmProvider.reset_thread_override! if defined?(LlmProvider)
    end

    def reset_configuration!
      Thread.current[THREAD_CONFIG_KEY] = nil
      Thread.current[THREAD_ENABLED_KEY] = nil
      @configuration = nil
      EmbeddingProvider.reset! if defined?(EmbeddingProvider)
      LlmProvider.reset! if defined?(LlmProvider)
    end
  end
end
