# frozen_string_literal: true

require "test_helper"

class AiConfigurationTest < ActiveSupport::TestCase
  AI_ENV_KEYS = %w[
    LLM_PROVIDER LLM_API_KEY LLM_MODEL LLM_API_BASE LLM_CONNECT_TIMEOUT LLM_READ_TIMEOUT
    EMBEDDING_PROVIDER EMBEDDING_API_KEY EMBEDDING_MODEL EMBEDDING_API_BASE EMBEDDING_DIMENSIONS
    EMBEDDING_CONNECT_TIMEOUT EMBEDDING_READ_TIMEOUT GROQ_API_KEY OPENAI_API_KEY
  ].freeze

  def setup
    @original_ai_env = AI_ENV_KEYS.each_with_object({}) { |k, h| h[k] = ENV[k] }
    AI_ENV_KEYS.each { |k| ENV.delete(k) }
    Ai.reset_configuration!
  end

  def teardown
    AI_ENV_KEYS.each do |k|
      ENV.delete(k)
    end
    ENV["LLM_PROVIDER"] = "dev"
    ENV["EMBEDDING_PROVIDER"] = "dev"
    Ai.reset_configuration!
  end

  test "loads independent configuration for LLM and Embedding providers" do
    ENV["LLM_PROVIDER"] = "groq"
    ENV["LLM_API_KEY"] = "gsk_test_12345"
    ENV["LLM_MODEL"] = "openai/gpt-oss-120b"
    ENV["LLM_API_BASE"] = "https://api.groq.com/openai/v1"

    ENV["EMBEDDING_PROVIDER"] = "dev"
    ENV["EMBEDDING_MODEL"] = "dev-keyword-v1"
    ENV["EMBEDDING_DIMENSIONS"] = "384"

    config = Ai::Configuration.new
    assert_equal "groq", config.llm_provider
    assert_equal "gsk_test_12345", config.llm_api_key
    assert_equal "openai/gpt-oss-120b", config.llm_model
    assert_equal "https://api.groq.com/openai/v1", config.llm_api_base

    assert_equal "dev", config.embedding_provider
    assert_equal "dev-keyword-v1", config.embedding_model
    assert_equal 384, config.embedding_dimensions
    assert config.validate!
  end

  test "rejects unsupported LLM provider" do
    ENV["LLM_PROVIDER"] = "unsupported_llm"
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/Unsupported LLM_PROVIDER: 'unsupported_llm'/i, err.message)
  end

  test "rejects unsupported embedding provider" do
    ENV["EMBEDDING_PROVIDER"] = "unsupported_embedding"
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/Unsupported EMBEDDING_PROVIDER: 'unsupported_embedding'/i, err.message)
  end

  test "rejects missing API key when LLM provider is openai" do
    ENV["LLM_PROVIDER"] = "openai"
    ENV["LLM_API_KEY"] = nil
    ENV["OPENAI_API_KEY"] = nil
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/LLM_API_KEY .* missing for 'openai'/i, err.message)
  end

  test "rejects missing API key when LLM provider is groq" do
    ENV["LLM_PROVIDER"] = "groq"
    ENV["LLM_API_KEY"] = nil
    ENV["GROQ_API_KEY"] = nil
    ENV["OPENAI_API_KEY"] = nil
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/LLM_API_KEY .* missing for 'groq'/i, err.message)
  end

  test "rejects groq key prefix when LLM provider is explicitly configured as openai" do
    ENV["LLM_PROVIDER"] = "openai"
    ENV["LLM_API_KEY"] = "gsk_groq_key_should_fail_for_openai"
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/LLM_PROVIDER is configured as 'openai', but the provided key has a 'gsk_' prefix/i, err.message)
  end

  test "rejects groq key prefix when embedding provider is explicitly configured as openai" do
    ENV["EMBEDDING_PROVIDER"] = "openai"
    ENV["EMBEDDING_API_KEY"] = "gsk_groq_key_cannot_embed"
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/EMBEDDING_PROVIDER is configured as 'openai', but the provided key has a 'gsk_' prefix/i, err.message)
  end

  test "rejects embedding dimensions that differ from the products.embedding column (384)" do
    ENV["EMBEDDING_PROVIDER"] = "dev"
    ENV["EMBEDDING_DIMENSIONS"] = "1024"
    config = Ai::Configuration.new

    err = assert_raises(Ai::ConfigurationError) do
      config.validate!
    end
    assert_match(/EMBEDDING_DIMENSIONS must be 384/i, err.message)
  end

  test "rejects dev and fake providers in production environment" do
    original_env = Rails.env
    begin
      Rails.env = "production"

      ENV["LLM_PROVIDER"] = "dev"
      config = Ai::Configuration.new
      err = assert_raises(Ai::ConfigurationError) do
        config.validate!
      end
      assert_match(/LLM_PROVIDER 'dev' is not permitted in production/i, err.message)

      ENV["LLM_PROVIDER"] = "openai"
      ENV["LLM_API_KEY"] = "sk-valid-production-key"
      ENV["EMBEDDING_PROVIDER"] = "fake"
      config = Ai::Configuration.new
      err2 = assert_raises(Ai::ConfigurationError) do
        config.validate!
      end
      assert_match(/EMBEDDING_PROVIDER 'fake' is not permitted in production/i, err2.message)
    ensure
      Rails.env = original_env
    end
  end
end
