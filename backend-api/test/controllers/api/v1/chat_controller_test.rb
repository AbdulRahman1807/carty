# frozen_string_literal: true

require "test_helper"

class Api::V1::ChatControllerTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  setup do
    @org = organizations(:default)
    @category = Category.create!(name: "Winter Gear", organization: @org)

    @vec = Array.new(1536) { 0.0 }
    @vec[0] = 1.0

    @product = Product.create!(
      name: "Polar Fleece Beanie",
      description: "Thermal insulated knit beanie hat for winter outdoor sports.",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [
        { name: "One Size", sku: "BN-01", price: 29.99, stock: 15, is_active: true }
      ]
    )
    @product.update_columns(
      embedding: @vec,
      embedding_source_hash: @product.calculate_embedding_source_hash,
      embedding_model: "fake-embedding-v1",
      embedded_at: Time.current
    )

    @fake_embedding = Ai::FakeEmbeddingProvider.new(default_vector: @vec)
    @fake_llm = Ai::FakeLlmProvider.new(default_response: {
      "message" => "We recommend the Polar Fleece Beanie for cold winter days.",
      "recommended_product_ids" => [@product.id]
    }.to_json)
  end

  test "rejects request without message param with 400 Bad Request" do
    post api_v1_chat_url, params: {}, as: :json

    assert_response :bad_request
    json = JSON.parse(response.body)
    refute json["success"]
    assert_match(/Message is required and cannot be blank/i, json["error"])
  end

  test "rejects request with blank whitespace message with 400 Bad Request" do
    post api_v1_chat_url, params: { message: "   \n\t  " }, as: :json

    assert_response :bad_request
    json = JSON.parse(response.body)
    refute json["success"]
    assert_match(/Message is required and cannot be blank/i, json["error"])
  end

  test "rejects request exceeding max message length with 400 Bad Request" do
    long_msg = "x" * (Ai::ChatOrchestrationService::MAX_MESSAGE_LENGTH + 1)
    post api_v1_chat_url, params: { message: long_msg }, as: :json

    assert_response :bad_request
    json = JSON.parse(response.body)
    refute json["success"]
    assert_match(/exceeds maximum allowed length/i, json["error"])
  end

  test "returns 404 Not Found when store context is unknown" do
    without_tenant do
      post api_v1_chat_url,
           params: { message: "Looking for beanies" },
           headers: { "X-Store-Slug" => "completely-unknown-store-12345" },
           as: :json

      assert_response :not_found
      json = JSON.parse(response.body)
      refute json["success"]
      assert_match(/Store not found/i, json["error"])
    end
  end

  test "successfully returns grounded recommendation with authoritative ProductBlueprint payload" do
    Ai::LlmProvider.with_provider(@fake_llm) do
      Ai::EmbeddingProvider.with_provider(@fake_embedding) do
        post api_v1_chat_url,
             params: { message: "Do you have any warm beanies?" },
             as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert json["success"]

        data = json["data"]
        assert_not_nil data
        assert_equal "We recommend the Polar Fleece Beanie for cold winter days.", data["message"]
        assert data["has_matches"]
        assert data["request_id"].present?

        # Validate authoritative product serialization
        products = data["products"]
        assert_equal 1, products.length

        p = products.first
        assert_equal @product.id, p["id"]
        assert_equal "Polar Fleece Beanie", p["name"]
        assert_equal "active", p["status"]
        assert_equal @org.id, p["org_id"]
        assert p["variants"].is_a?(Array)
        assert_equal "One Size", p["variants"].first["name"]
        assert_equal "29.99", p["variants"].first["price"].to_s
        assert_equal "Winter Gear", p["category"]["name"]
      end
    end
  end

  test "accepts and processes conversation history" do
    history = [
      { role: "user", content: "Hi, I am shopping for winter clothes." },
      { role: "assistant", content: "Hello! We have beanies, jackets, and gloves." }
    ]

    Ai::LlmProvider.with_provider(@fake_llm) do
      Ai::EmbeddingProvider.with_provider(@fake_embedding) do
        post api_v1_chat_url,
             params: {
               message: "Show me hats",
               messages: history
             },
             as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert json["success"]

        # Verify history was forwarded to LLM
        assert_equal 1, @fake_llm.call_count
        call_messages = @fake_llm.calls.first[:messages]
        assert call_messages.any? { |m| m[:content] == "Hi, I am shopping for winter clothes." }
      end
    end
  end

  test "returns 503 Service Unavailable when LLM provider fails" do
    failing_llm = Ai::FakeLlmProvider.new
    failing_llm.error_to_raise = Ai::TransientError.new("Upstream OpenAI gateway timeout")

    Ai::LlmProvider.with_provider(failing_llm) do
      Ai::EmbeddingProvider.with_provider(@fake_embedding) do
        post api_v1_chat_url, params: { message: "Recommend a gift" }, as: :json

        assert_response :service_unavailable
        json = JSON.parse(response.body)
        refute json["success"]
        assert_match(/AI Shopping Assistant is temporarily unavailable/i, json["error"])
      end
    end
  end

  test "returns 503 Service Unavailable when embedding retrieval fails" do
    failing_embedding = Ai::FakeEmbeddingProvider.new
    failing_embedding.error_to_raise = Ai::TransientError.new("Embedding service down")

    Ai::LlmProvider.with_provider(@fake_llm) do
      Ai::EmbeddingProvider.with_provider(failing_embedding) do
        post api_v1_chat_url, params: { message: "Recommend a gift" }, as: :json

        assert_response :service_unavailable
        json = JSON.parse(response.body)
        refute json["success"]
        assert_match(/AI Shopping Assistant is temporarily unavailable/i, json["error"])
      end
    end
  end

  test "throttles chat requests exceeding rate limit returning structured 429" do
    freeze_time do
      Rack::Attack.enabled = true
      Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
      Rack::Attack.reset!

      limit = 20
      test_ip = "198.51.100.77"

      Ai::LlmProvider.with_provider(@fake_llm) do
        Ai::EmbeddingProvider.with_provider(@fake_embedding) do
          # 20 allowed requests
          limit.times do |i|
            post api_v1_chat_url,
                 params: { message: "Query #{i}" },
                 headers: { "REMOTE_ADDR" => test_ip },
                 as: :json

            assert_not_equal 429, response.status, "Request #{i + 1} should be below limit"
          end

          # 21st request triggers throttle
          post api_v1_chat_url,
               params: { message: "Query exceeded" },
               headers: { "REMOTE_ADDR" => test_ip },
               as: :json

          assert_response :too_many_requests
          assert response.headers["Retry-After"].present?
          assert_equal "application/json; charset=utf-8", response.headers["Content-Type"]

          json = JSON.parse(response.body)
          assert_equal "rate_limit_exceeded", json.dig("error", "code")
          assert_match(/Too many requests/i, json.dig("error", "message"))
        end
      end
    ensure
      Rack::Attack.reset!
      Rack::Attack.enabled = false
    end
  end
end
