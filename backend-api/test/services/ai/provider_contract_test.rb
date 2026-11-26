# frozen_string_literal: true

require "test_helper"
require "net/http"

class AiProviderContractTest < ActiveSupport::TestCase
  def stub_net_http(fake_response)
    stub_proc = ->(*_) {
      mock_http = Object.new
      def mock_http.use_ssl=(val); end
      def mock_http.open_timeout=(val); end
      def mock_http.read_timeout=(val); end

      mock_http.define_singleton_method(:request) do |_req|
        fake_response
      end
      mock_http
    }

    Net::HTTP.stub(:new, stub_proc) do
      yield
    end
  end

  # ----------------------------------------------------------------------------
  # Embedding Provider Contract Tests
  # ----------------------------------------------------------------------------
  test "DevEmbeddingProvider conforms to EmbeddingProvider contract" do
    provider = Ai::DevEmbeddingProvider.new
    assert_equal "dev-keyword-v1", provider.model_id
    assert_equal 384, provider.dimensions

    vec = provider.generate_embedding("classic leather jacket")
    assert_equal 384, vec.length
    assert(vec.all? { |v| v.is_a?(Numeric) && v.to_f.finite? })
    assert_equal 1.0, vec[0] # jacket maps to index 0

    assert_raises(Ai::ValidationError) do
      provider.generate_embedding("   ")
    end
  end

  test "FakeEmbeddingProvider conforms to EmbeddingProvider contract" do
    provider = Ai::FakeEmbeddingProvider.new(model_id: "test-fake-v1")
    assert_equal "test-fake-v1", provider.model_id
    assert_equal 384, provider.dimensions

    vec = provider.generate_embedding("any search query")
    assert_equal 384, vec.length
    assert(vec.all? { |v| v.is_a?(Numeric) && v.to_f.finite? })

    assert_raises(Ai::ValidationError) do
      provider.generate_embedding(nil)
    end
  end

  test "OpenaiEmbeddingProvider conforms to EmbeddingProvider contract with stubbed HTTP" do
    provider = Ai::OpenaiEmbeddingProvider.new(api_key: "sk-contract-test-key")
    assert_equal "text-embedding-3-small", provider.model_id
    assert_equal 384, provider.dimensions

    fake_vector = Array.new(384) { 0.05 }
    success_body = {
      object: "list",
      data: [{ object: "embedding", index: 0, embedding: fake_vector }],
      model: "text-embedding-3-small",
      usage: { prompt_tokens: 5, total_tokens: 5 },
    }.to_json

    success_resp = Net::HTTPSuccess.new("1.1", "200", "OK")
    success_resp.instance_variable_set(:@read, true)
    success_resp.body = success_body

    stub_net_http(success_resp) do
      vec = provider.generate_embedding("shoes")
      assert_equal 384, vec.length
      assert(vec.all? { |v| v.is_a?(Numeric) && v.to_f.finite? })
    end

    assert_raises(Ai::ValidationError) do
      provider.generate_embedding("")
    end
  end

  # ----------------------------------------------------------------------------
  # LLM Provider Contract Tests
  # ----------------------------------------------------------------------------
  test "DevLlmProvider conforms to LlmProvider contract" do
    provider = Ai::DevLlmProvider.new
    assert_equal "dev-catalog-v1", provider.model_id

    messages = [
      { role: "system", content: "You are a shopping assistant" },
      { role: "user", content: <<~MSG },
        <catalog_context>
        Product ID: 42
        Title: Denim Jacket
        Category: Jackets
        Description: Classic blue denim.
        Variants: Medium (₹2,499.00, 4 in stock)
        Attributes: None
        ---
        Product ID: 43
        Title: Rain Jacket
        Variants: Standard
        </catalog_context>
        I need a jacket
      MSG
    ]

    res = provider.chat_completion(messages: messages)
    assert res.respond_to?(:content)
    assert res.respond_to?(:raw_content)
    assert res.respond_to?(:model)
    assert res.respond_to?(:usage)

    parsed = JSON.parse(res.content)
    assert_equal [42, 43], parsed["recommended_product_ids"]
    assert_includes parsed["message"], "Denim Jacket (₹2,499.00)"

    assert_raises(Ai::ValidationError) do
      provider.chat_completion(messages: [])
    end
  end

  test "FakeLlmProvider conforms to LlmProvider contract" do
    provider = Ai::FakeLlmProvider.new(model_id: "test-fake-llm")
    assert_equal "test-fake-llm", provider.model_id

    messages = [{ role: "user", content: "Hello" }]
    res = provider.chat_completion(messages: messages)

    assert res.respond_to?(:content)
    assert res.respond_to?(:raw_content)
    assert res.respond_to?(:model)
    assert res.respond_to?(:usage)

    assert_raises(Ai::ValidationError) do
      provider.chat_completion(messages: [])
    end
  end

  test "OpenaiLlmProvider conforms to LlmProvider contract and error mapping" do
    provider = Ai::OpenaiLlmProvider.new(api_key: "sk-openai-contract-key")
    assert_equal "gpt-4o-mini", provider.model_id

    messages = [{ role: "user", content: "Recommend shoes" }]

    # 1. Success response
    success_body = {
      choices: [{ index: 0, message: { role: "assistant", content: '{"message":"Cool shoes"}' } }],
      model: "gpt-4o-mini",
      usage: { prompt_tokens: 10, completion_tokens: 5, total_tokens: 15 },
    }.to_json

    success_resp = Net::HTTPSuccess.new("1.1", "200", "OK")
    success_resp.instance_variable_set(:@read, true)
    success_resp.body = success_body

    stub_net_http(success_resp) do
      res = provider.chat_completion(messages: messages)
      assert_equal '{"message":"Cool shoes"}', res.content
    end

    # 2. 401 Unauthorized -> AuthenticationError
    auth_resp = Net::HTTPUnauthorized.new("1.1", "401", "Unauthorized")
    auth_resp.instance_variable_set(:@read, true)
    auth_resp.body = '{"error":{"message":"Invalid API key"}}'

    stub_net_http(auth_resp) do
      assert_raises(Ai::AuthenticationError) do
        provider.chat_completion(messages: messages)
      end
    end

    # 3. 429 RateLimit -> RateLimitError
    rate_resp = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
    rate_resp.instance_variable_set(:@read, true)
    rate_resp.body = '{"error":{"message":"Rate limit exceeded"}}'

    stub_net_http(rate_resp) do
      assert_raises(Ai::RateLimitError) do
        provider.chat_completion(messages: messages)
      end
    end

    # 4. 500 Server Error -> TransientError
    server_resp = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
    server_resp.instance_variable_set(:@read, true)
    server_resp.body = '{"error":{"message":"Internal server error"}}'

    stub_net_http(server_resp) do
      assert_raises(Ai::TransientError) do
        provider.chat_completion(messages: messages)
      end
    end
  end

  test "GroqLlmProvider conforms to LlmProvider contract and error mapping" do
    provider = Ai::GroqLlmProvider.new(api_key: "gsk_groq_contract_key")
    assert_equal "openai/gpt-oss-120b", provider.model_id

    messages = [{ role: "user", content: "Recommend jacket" }]

    # 1. Success response
    success_body = {
      choices: [{ index: 0, message: { role: "assistant", content: '{"message":"Cool jacket"}' }, finish_reason: "stop" }],
      model: "openai/gpt-oss-120b",
      usage: { prompt_tokens: 12, completion_tokens: 6, total_tokens: 18 },
    }.to_json

    success_resp = Net::HTTPSuccess.new("1.1", "200", "OK")
    success_resp.instance_variable_set(:@read, true)
    success_resp.body = success_body

    stub_net_http(success_resp) do
      res = provider.chat_completion(messages: messages)
      assert_equal '{"message":"Cool jacket"}', res.content
    end

    # 2. 401 Unauthorized -> AuthenticationError
    auth_resp = Net::HTTPUnauthorized.new("1.1", "401", "Unauthorized")
    auth_resp.instance_variable_set(:@read, true)
    auth_resp.body = '{"error":{"message":"Invalid Groq key"}}'

    stub_net_http(auth_resp) do
      assert_raises(Ai::AuthenticationError) do
        provider.chat_completion(messages: messages)
      end
    end

    # 3. 429 RateLimit -> RateLimitError
    rate_resp = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
    rate_resp.instance_variable_set(:@read, true)
    rate_resp.body = '{"error":{"message":"Rate limit exceeded"}}'

    stub_net_http(rate_resp) do
      assert_raises(Ai::RateLimitError) do
        provider.chat_completion(messages: messages)
      end
    end

    # 4. 503 Service Unavailable -> TransientError
    server_resp = Net::HTTPServiceUnavailable.new("1.1", "503", "Service Unavailable")
    server_resp.instance_variable_set(:@read, true)
    server_resp.body = '{"error":{"message":"Engine overloaded"}}'

    stub_net_http(server_resp) do
      assert_raises(Ai::TransientError) do
        provider.chat_completion(messages: messages)
      end
    end
  end
end
