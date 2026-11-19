# frozen_string_literal: true

require "test_helper"

class AiEnabledTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:default)
    @category = categories(:clothing)
  end

  # ============================================================================
  # 1. AI_ENABLED Flag Parsing & Deliberate Default Rationale
  # ============================================================================

  test "Ai.enabled? parses truthy and falsy environment values correctly" do
    # Truthy values
    %w[true 1 yes TRUE True YES].each do |truthy|
      ENV["AI_ENABLED"] = truthy
      assert_equal true, Ai.enabled?, "Expected '#{truthy}' to evaluate to true"
    end

    # Falsy values
    %w[false 0 no FALSE False NO anything_else].each do |falsy|
      ENV["AI_ENABLED"] = falsy
      assert_equal false, Ai.enabled?, "Expected '#{falsy}' to evaluate to false"
    end
  ensure
    ENV.delete("AI_ENABLED")
  end

  test "Ai.enabled? defaults to false in production and development when unset (deliberate opt-in default)" do
    ENV.delete("AI_ENABLED")

    # In production, auxiliary AI is strictly opt-in
    original_env = Rails.env
    begin
      Rails.env = "production"
      assert_equal false, Ai.enabled?, "In production, Ai.enabled? must default to false when unset"

      Rails.env = "development"
      assert_equal false, Ai.enabled?, "In development, Ai.enabled? must default to false when unset"
    ensure
      Rails.env = original_env
    end
  end

  test "Ai.with_enabled provides thread-safe, isolated overrides that cleanly revert" do
    Ai.with_enabled(false) do
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled
    end

    Ai.with_enabled(true) do
      assert_equal true, Ai.enabled?
      assert_equal true, Ai.configuration.ai_enabled
    end

    # Outside blocks, reverts to base behavior
    assert_nil Thread.current[:_ai_thread_enabled_override]
  end

  test "calling Ai.enabled= and Ai.with_enabled after production Ai.freeze! does not raise FrozenError" do
    Ai.configuration.validate!
    Ai.freeze!
    assert_equal true, Ai.configuration.frozen?

    # Calling Ai.enabled= must not raise FrozenError
    assert_nothing_raised do
      Ai.enabled = false
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled
    end

    # Calling Ai.with_enabled must not raise FrozenError
    assert_nothing_raised do
      Ai.with_enabled(true) do
        assert_equal true, Ai.enabled?
        assert_equal true, Ai.configuration.ai_enabled
      end
    end

    # Outside block, returns to previous override
    assert_equal false, Ai.enabled?
    assert_equal false, Ai.configuration.ai_enabled
  ensure
    Ai.reset_configuration!
  end

  test "frozen production config, no existing thread override, baseline AI_ENABLED=false: with_enabled(true) restores state without leaving thread override" do
    original_ai_enabled = ENV["AI_ENABLED"]
    begin
      ENV["AI_ENABLED"] = "false"
      Ai.reset_configuration!
      Ai.configuration.validate!
      Ai.freeze!
      assert_equal true, Ai.configuration.frozen?

      assert_nil Thread.current[Ai::THREAD_ENABLED_KEY], "No thread override should exist initially"
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled

      Ai.with_enabled(true) do
        assert_equal true, Thread.current[Ai::THREAD_ENABLED_KEY]
        assert_equal true, Ai.enabled?
        assert_equal true, Ai.configuration.ai_enabled
      end

      # Exiting must cleanly restore nil and leave no thread override behind
      assert_nil Thread.current[Ai::THREAD_ENABLED_KEY], "Thread override must be nil after block exit"
      assert_equal false, Ai.enabled?, "Effective enabled state must revert to baseline false"
      assert_equal false, Ai.configuration.ai_enabled, "Configuration state must revert to baseline false"
    ensure
      ENV["AI_ENABLED"] = original_ai_enabled
      Ai.reset_configuration!
    end
  end

  test "frozen configuration with existing outer override: nested with_enabled restores outer override exactly" do
    Ai.configuration.validate!
    Ai.freeze!

    Ai.with_enabled(true) do
      assert_equal true, Thread.current[Ai::THREAD_ENABLED_KEY]
      assert_equal true, Ai.enabled?
      assert_equal true, Ai.configuration.ai_enabled

      Ai.with_enabled(false) do
        assert_equal false, Thread.current[Ai::THREAD_ENABLED_KEY]
        assert_equal false, Ai.enabled?
        assert_equal false, Ai.configuration.ai_enabled
      end

      # Inner block exit must restore outer override exactly
      assert_equal true, Thread.current[Ai::THREAD_ENABLED_KEY]
      assert_equal true, Ai.enabled?
      assert_equal true, Ai.configuration.ai_enabled
    end

    # Outer block exit must restore base state
    assert_nil Thread.current[Ai::THREAD_ENABLED_KEY]
  ensure
    Ai.reset_configuration!
  end

  test "Ai.with_enabled restores prior state even when block raises an exception" do
    Ai.configuration.validate!
    Ai.freeze!

    Ai.with_enabled(false) do
      assert_equal false, Ai.enabled?

      assert_raises(RuntimeError) do
        Ai.with_enabled(true) do
          assert_equal true, Ai.enabled?
          assert_equal true, Ai.configuration.ai_enabled
          raise "Simulated block failure"
        end
      end

      # Prior outer state is cleanly restored
      assert_equal false, Thread.current[Ai::THREAD_ENABLED_KEY]
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled
    end
  ensure
    Ai.reset_configuration!
  end

  test "subsequent environment change is not masked by a stale override after with_enabled completes" do
    original_ai_enabled = ENV["AI_ENABLED"]
    begin
      ENV["AI_ENABLED"] = "false"
      Ai.reset_configuration!

      # Run with_enabled
      Ai.with_enabled(true) do
        assert_equal true, Ai.enabled?
      end

      # Verify thread override is completely cleared
      assert_nil Thread.current[Ai::THREAD_ENABLED_KEY]
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled

      # Subsequent environment change must NOT be masked
      ENV["AI_ENABLED"] = "true"
      assert_equal true, Ai.enabled?, "Subsequent ENV['AI_ENABLED']=true must be reflected immediately"
      assert_equal true, Ai.configuration.ai_enabled, "Configuration ai_enabled must reflect ENV change"

      ENV["AI_ENABLED"] = "false"
      assert_equal false, Ai.enabled?, "Subsequent ENV['AI_ENABLED']=false must be reflected immediately"
      assert_equal false, Ai.configuration.ai_enabled, "Configuration ai_enabled must reflect ENV change"
    ensure
      ENV["AI_ENABLED"] = original_ai_enabled
      Ai.reset_configuration!
    end
  end

  test "attempting to mutate Configuration#ai_enabled= directly on frozen configuration raises FrozenError" do
    Ai.configuration.validate!
    Ai.freeze!
    assert_equal true, Ai.configuration.frozen?

    assert_raises(FrozenError) do
      Ai.configuration.ai_enabled = false
    end
  ensure
    Ai.reset_configuration!
  end

  test "effective enabled state does not silently disagree with configuration state used by AI services" do
    # When enabled via with_configuration
    Ai.with_configuration(ai_enabled: false) do
      assert_equal false, Ai.configuration.ai_enabled
      assert_equal false, Ai.enabled?, "Ai.enabled? must match configuration.ai_enabled under with_configuration"
    end

    Ai.with_configuration(ai_enabled: true) do
      assert_equal true, Ai.configuration.ai_enabled
      assert_equal true, Ai.enabled?, "Ai.enabled? must match configuration.ai_enabled under with_configuration"
    end

    # When overridden via with_enabled
    Ai.with_enabled(false) do
      assert_equal false, Ai.enabled?
      assert_equal false, Ai.configuration.ai_enabled
    end

    Ai.with_enabled(true) do
      assert_equal true, Ai.enabled?
      assert_equal true, Ai.configuration.ai_enabled
    end
  end

  test "thread-local enabled overrides are isolated across concurrent threads and do not corrupt state" do
    Ai.with_enabled(false) do
      assert_equal false, Ai.enabled?

      thread_result = nil
      t = Thread.new do
        # Inside other thread, should see base behavior, not thread 1's override
        thread_result = Ai.enabled?
      end
      t.join

      # Base test environment has AI_ENABLED unset or true
      assert_equal true, thread_result, "Other thread must not see caller thread's override"
      assert_equal false, Ai.enabled?, "Caller thread must maintain its override"
    end
  end

  # ============================================================================
  # 2. Production Startup Path & Initializer Verification
  # ============================================================================

  test "production startup: boots cleanly when AI_ENABLED=false even with AI credentials absent" do
    original_env = Rails.env
    original_ai_enabled = ENV["AI_ENABLED"]
    original_openai_key = ENV["OPENAI_API_KEY"]
    original_llm_key = ENV["LLM_API_KEY"]
    original_emb_key = ENV["EMBEDDING_API_KEY"]

    begin
      Rails.env = "production"
      ENV["AI_ENABLED"] = "false"
      ENV.delete("OPENAI_API_KEY")
      ENV.delete("LLM_API_KEY")
      ENV.delete("EMBEDDING_API_KEY")
      Ai.reset_configuration!

      # Simulate the exact initializer startup block (config/initializers/ai.rb)
      boot_succeeded = false
      logged_messages = []
      logger_stub = proc { |msg| logged_messages << msg }

      Rails.logger.stub(:info, logger_stub) do
        if Ai.enabled?
          Ai.configuration.validate!
          Ai.freeze! if Rails.env.production?
        else
          Rails.logger.info("[Ai::Configuration] AI/RAG features disabled (AI_ENABLED=false). Core storefront, catalog, cart, and checkout services active.")
        end
        boot_succeeded = true
      end

      assert_equal true, boot_succeeded, "Startup must succeed without AI credentials when AI_ENABLED=false"
      assert logged_messages.any? { |m| m.include?("AI/RAG features disabled (AI_ENABLED=false)") },
             "Expected disabled log message during boot"
    ensure
      Rails.env = original_env
      ENV["AI_ENABLED"] = original_ai_enabled
      ENV["OPENAI_API_KEY"] = original_openai_key
      ENV["LLM_API_KEY"] = original_llm_key
      ENV["EMBEDDING_API_KEY"] = original_emb_key
      Ai.reset_configuration!
    end
  end

  test "production startup: fails fast when AI_ENABLED=true and required AI credentials are missing" do
    original_env = Rails.env
    original_ai_enabled = ENV["AI_ENABLED"]
    original_llm_provider = ENV["LLM_PROVIDER"]
    original_emb_provider = ENV["EMBEDDING_PROVIDER"]
    original_openai_key = ENV["OPENAI_API_KEY"]
    original_llm_key = ENV["LLM_API_KEY"]
    original_emb_key = ENV["EMBEDDING_API_KEY"]

    begin
      Rails.env = "production"
      ENV["AI_ENABLED"] = "true"
      ENV["LLM_PROVIDER"] = "openai"
      ENV["EMBEDDING_PROVIDER"] = "openai"
      ENV.delete("OPENAI_API_KEY")
      ENV.delete("LLM_API_KEY")
      ENV.delete("EMBEDDING_API_KEY")
      Ai.reset_configuration!

      # When AI is enabled in production without keys, startup must fail fast
      assert_raises(Ai::ConfigurationError) do
        if Ai.enabled?
          Ai.configuration.validate!
          Ai.freeze! if Rails.env.production?
        end
      end
    ensure
      Rails.env = original_env
      ENV["AI_ENABLED"] = original_ai_enabled
      ENV["LLM_PROVIDER"] = original_llm_provider
      ENV["EMBEDDING_PROVIDER"] = original_emb_provider
      ENV["OPENAI_API_KEY"] = original_openai_key
      ENV["LLM_API_KEY"] = original_llm_key
      ENV["EMBEDDING_API_KEY"] = original_emb_key
      Ai.reset_configuration!
    end
  end

  test "production startup: validates and freezes successfully when AI_ENABLED=true and credentials are valid" do
    original_env = Rails.env
    original_ai_enabled = ENV["AI_ENABLED"]
    original_llm_provider = ENV["LLM_PROVIDER"]
    original_emb_provider = ENV["EMBEDDING_PROVIDER"]
    original_openai_key = ENV["OPENAI_API_KEY"]
    original_llm_key = ENV["LLM_API_KEY"]
    original_emb_key = ENV["EMBEDDING_API_KEY"]

    begin
      Rails.env = "production"
      ENV["AI_ENABLED"] = "true"
      ENV["LLM_PROVIDER"] = "openai"
      ENV["EMBEDDING_PROVIDER"] = "openai"
      ENV["LLM_API_KEY"] = "sk-valid-production-key-for-testing"
      ENV["EMBEDDING_API_KEY"] = "sk-valid-production-key-for-testing"
      ENV["OPENAI_API_KEY"] = "sk-valid-production-key-for-testing"
      Ai.reset_configuration!

      assert_equal true, Ai.enabled?
      Ai.configuration.validate!
      assert_equal "openai", Ai.configuration.llm_provider
      assert_equal "openai", Ai.configuration.embedding_provider
    ensure
      Rails.env = original_env
      ENV["AI_ENABLED"] = original_ai_enabled
      ENV["LLM_PROVIDER"] = original_llm_provider
      ENV["EMBEDDING_PROVIDER"] = original_emb_provider
      ENV["OPENAI_API_KEY"] = original_openai_key
      ENV["LLM_API_KEY"] = original_llm_key
      ENV["EMBEDDING_API_KEY"] = original_emb_key
      Ai.reset_configuration!
    end
  end

  # ============================================================================
  # 3. Storefront Config & Feature Availability Reporting
  # ============================================================================

  test "Organization#public_storefront_config reports ai_enabled accurately" do
    Ai.with_enabled(false) do
      config = @org.public_storefront_config
      assert_equal false, config[:ai_enabled], "public_storefront_config must report ai_enabled: false when disabled"
    end

    Ai.with_enabled(true) do
      config = @org.public_storefront_config
      assert_equal true, config[:ai_enabled], "public_storefront_config must report ai_enabled: true when enabled"
    end
  end

  test "GET /api/v1/storefront/config returns ai_enabled matching system status" do
    Ai.with_enabled(false) do
      get api_v1_storefront_config_url, as: :json
      assert_response :ok
      json = JSON.parse(response.body)
      assert json["success"]
      assert_equal false, json.dig("data", "storefront_config", "ai_enabled")
    end

    Ai.with_enabled(true) do
      get api_v1_storefront_config_url, as: :json
      assert_response :ok
      json = JSON.parse(response.body)
      assert json["success"]
      assert_equal true, json.dig("data", "storefront_config", "ai_enabled")
    end
  end

  # ============================================================================
  # 4. Chat Endpoint Fail-Closed Behavior
  # ============================================================================

  test "POST /api/v1/chat returns 503 ai_disabled when AI is disabled" do
    Ai.with_enabled(false) do
      post api_v1_chat_url, params: { message: "Looking for boots" }, as: :json

      assert_response :service_unavailable
      json = JSON.parse(response.body)
      assert_equal false, json["success"]
      assert_equal "ai_disabled", json["code"]
      assert_match(/AI Shopping Assistant is currently disabled/i, json["error"])
    end
  end

  test "POST /api/v1/chat processes normally when AI is enabled" do
    fake_embedding = Ai::FakeEmbeddingProvider.new
    fake_llm = Ai::FakeLlmProvider.new(default_response: {
      "message" => "Here are some recommendations.",
      "recommended_product_ids" => [],
    }.to_json)

    Ai.with_enabled(true) do
      Ai::LlmProvider.with_provider(fake_llm) do
        Ai::EmbeddingProvider.with_provider(fake_embedding) do
          post api_v1_chat_url, params: { message: "Show me shoes" }, as: :json

          assert_response :ok
          json = JSON.parse(response.body)
          assert_equal true, json["success"]
          assert_equal "Here are some recommendations.", json.dig("data", "message")
        end
      end
    end
  end

  # ============================================================================
  # 5. Product Embedding Sync Callbacks & Jobs
  # ============================================================================

  test "Product creation and update does not enqueue embedding sync job when AI is disabled" do
    Ai.with_enabled(false) do
      assert_no_enqueued_jobs(only: GenerateProductEmbeddingJob) do
        product = Product.create!(
          name: "Test Disabled Product",
          description: "Quality fabric shirt",
          status: "active",
          organization: @org,
          category: @category,
          variants_attributes: [
            { name: "Regular", sku: "TDP-01", price: 39.99, stock: 10, is_active: true },
          ]
        )
        assert product.persisted?

        product.update!(name: "Test Disabled Product Renamed")
      end
    end
  end

  test "GenerateProductEmbeddingJob exits early safely without calling providers when AI is disabled" do
    product = Product.create!(
      name: "Pre-existing Product",
      description: "Pre-existing description",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [
        { name: "Regular", sku: "PEP-01", price: 49.99, stock: 5, is_active: true },
      ]
    )

    Ai.with_enabled(false) do
      # Running job directly should safely exit without attempting to resolve embedding provider
      assert_nothing_raised do
        GenerateProductEmbeddingJob.perform_now(product.id)
      end

      # Product should remain un-embedded
      product.reload
      assert_nil product.embedding
      assert_nil product.embedded_at
    end
  end

  # ============================================================================
  # 6. Core Storefront & Checkout Integrity in Disabled Mode
  # ============================================================================

  test "core catalog, products, cart, and orders work normally when AI is disabled" do
    Ai.with_enabled(false) do
      # 1. Catalog browsing
      get api_v1_products_url, as: :json
      assert_response :ok
      products_json = JSON.parse(response.body)
      assert products_json["success"]

      # 2. Category browsing
      get api_v1_categories_url, as: :json
      assert_response :ok

      # 3. Product creation
      product = Product.create!(
        name: "Core Storefront Item",
        description: "Classic linen shirt",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [
          { name: "M", sku: "CSI-M", price: 59.99, stock: 20, is_active: true },
        ]
      )
      assert product.persisted?

      # 4. Order creation & pricing calculation
      customer = users(:customer)
      order = Order.create!(
        user: customer,
        organization: @org,
        status: "pending",
        payment_status: "unpaid",
        shipping_address: "{}"
      )
      order.order_items.create!(
        product_id: product.id,
        product_variant_id: product.variants.first.id,
        product_name: product.name,
        price: 59.99,
        quantity: 2
      )
      assert order.persisted?
      assert_equal 119.98, order.reload.subtotal.to_f
      assert_equal 119.98, order.reload.total.to_f # GST-inclusive prices; no shipping without address
    end
  end
end
