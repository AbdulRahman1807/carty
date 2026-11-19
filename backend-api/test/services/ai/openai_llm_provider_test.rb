# frozen_string_literal: true

require "test_helper"

module Ai
  class OpenaiLlmProviderTest < ActiveSupport::TestCase
    setup do
      @api_key = "sk-test-chat-key-67890"
      @provider = OpenaiLlmProvider.new(api_key: @api_key)
      @valid_messages = [
        { role: "system", content: "You are a helpful shopping assistant." },
        { role: "user", content: "Do you have waterproof hiking boots?" },
      ]
    end

    test "initializes with default configuration" do
      provider = OpenaiLlmProvider.new(api_key: @api_key)

      assert_equal "gpt-4o-mini", provider.model
      assert_equal 5.0, provider.connect_timeout
      assert_equal 15.0, provider.read_timeout
      assert_equal "https://api.openai.com/v1", provider.api_base
    end

    test "initializes with custom configuration options" do
      provider = OpenaiLlmProvider.new(
        api_key: @api_key,
        model: "gpt-4o",
        connect_timeout: 3.5,
        read_timeout: 20.0,
        api_base: "https://custom-openai-proxy.internal/v1"
      )

      assert_equal "gpt-4o", provider.model
      assert_equal 3.5, provider.connect_timeout
      assert_equal 20.0, provider.read_timeout
      assert_equal "https://custom-openai-proxy.internal/v1", provider.api_base
    end

    test "raises ValidationError when messages array is blank or empty" do
      assert_raises ValidationError do
        @provider.chat_completion(messages: [])
      end

      assert_raises ValidationError do
        @provider.chat_completion(messages: nil)
      end
    end

    test "raises ConfigurationError when API key is missing from args and environment" do
      provider_without_key = OpenaiLlmProvider.new(api_key: nil)

      with_env("OPENAI_API_KEY" => nil) do
        error = assert_raises ConfigurationError do
          provider_without_key.chat_completion(messages: @valid_messages)
        end
        assert_match(/OpenAI API key is missing/i, error.message)
      end
    end

    test "successfully returns Response with content and usage on HTTP 200" do
      llm_response_json = {
        id: "chatcmpl-test-123",
        object: "chat.completion",
        created: 1700000000,
        model: "gpt-4o-mini-2024-07-18",
        choices: [
          {
            index: 0,
            message: {
              role: "assistant",
              content: "{\"message\":\"Yes, we have waterproof hiking boots in stock!\",\"recommended_product_ids\":[10, 12]}",
            },
            finish_reason: "stop",
          },
        ],
        usage: {
          prompt_tokens: 120,
          completion_tokens: 45,
          total_tokens: 165,
        },
      }.to_json

      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = llm_response_json

      stub_request_and_assert(fake_response) do |res, requested_body, headers|
        assert_instance_of LlmProvider::Response, res
        assert_equal "{\"message\":\"Yes, we have waterproof hiking boots in stock!\",\"recommended_product_ids\":[10, 12]}", res.content
        assert_equal "gpt-4o-mini-2024-07-18", res.model
        assert_equal 165, res.usage["total_tokens"]
        assert_equal 120, res.usage["prompt_tokens"]
        assert_equal 45, res.usage["completion_tokens"]
        assert_equal res.usage, @provider.last_usage

        # Verify outgoing payload
        assert_equal "gpt-4o-mini", requested_body["model"]
        assert_equal 2, requested_body["messages"].length
        assert_equal "Bearer #{@api_key}", headers["Authorization"]
      end
    end

    test "supports custom response_format and temperature in request payload" do
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = {
        choices: [{ message: { content: "{\"result\": \"ok\"}" } }],
        usage: { total_tokens: 20 },
      }.to_json

      stub_request_and_assert(fake_response) do |_, requested_body, _|
        assert_equal({ "type" => "json_object" }, requested_body["response_format"])
        assert_equal 0.2, requested_body["temperature"]
        assert_equal 500, requested_body["max_tokens"]
      end
    end

    test "raises AuthenticationError on HTTP 401/403 and never leaks API key in error message" do
      [401, 403].each do |code|
        fake_response = Net::HTTPUnauthorized.new("1.1", code.to_s, "Unauthorized")
        fake_response.instance_variable_set(:@read, true)
        fake_response.body = { error: { message: "Invalid API key or organization" } }.to_json

        stub_request_and_assert(fake_response) do
          error = assert_raises AuthenticationError do
            @provider.chat_completion(messages: @valid_messages)
          end
          assert_match(/authentication failed with HTTP #{code}/i, error.message)
          assert_not_includes error.message, @api_key
        end
      end
    end

    test "raises RateLimitError on HTTP 429" do
      fake_response = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { error: { message: "Rate limit reached for requests per minute" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises RateLimitError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/rate limit or quota exceeded/i, error.message)
      end
    end

    test "raises TransientError on HTTP 500 and 503 server errors" do
      [500, 503].each do |code|
        fake_response = Net::HTTPResponse.new("1.1", code.to_s, "Server Error")
        fake_response.instance_variable_set(:@read, true)
        fake_response.body = { error: { message: "Internal server error" } }.to_json

        stub_request_and_assert(fake_response) do
          error = assert_raises TransientError do
            @provider.chat_completion(messages: @valid_messages)
          end
          assert_match(/server error \(HTTP #{code}\)/i, error.message)
        end
      end
    end

    test "raises TransientError on connection and read timeouts" do
      # Connection timeout
      Net::HTTP.stub(:new, ->(*_) {
        mock_http = Object.new
        def mock_http.use_ssl=(val); end
        def mock_http.open_timeout=(val); end
        def mock_http.read_timeout=(val); end
        mock_http.define_singleton_method(:request) { |_req| raise Net::OpenTimeout, "execution expired" }
        mock_http
      }) do
        error = assert_raises TransientError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/connection timed out/i, error.message)
      end

      # Read timeout
      Net::HTTP.stub(:new, ->(*_) {
        mock_http = Object.new
        def mock_http.use_ssl=(val); end
        def mock_http.open_timeout=(val); end
        def mock_http.read_timeout=(val); end
        mock_http.define_singleton_method(:request) { |_req| raise Net::ReadTimeout, "execution expired" }
        mock_http
      }) do
        error = assert_raises TransientError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/read timed out/i, error.message)
      end
    end

    test "raises ValidationError on invalid or empty JSON response body" do
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = "<html><body>502 Bad Gateway</body></html>"

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Malformed JSON received/i, error.message)
      end
    end

    test "raises ValidationError when choices array is missing or empty" do
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { id: "test", choices: [] }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/missing or empty 'choices' array/i, error.message)
      end
    end

    test "raises ValidationError when assistant content is blank" do
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = {
        choices: [{ message: { role: "assistant", content: "   " } }],
      }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/content was empty/i, error.message)
      end
    end

    private

    def stub_request_and_assert(fake_response, &block)
      captured_body = nil
      captured_headers = {}

      stub_proc = ->(*_) {
        mock_http = Object.new
        def mock_http.use_ssl=(val); end
        def mock_http.open_timeout=(val); end
        def mock_http.read_timeout=(val); end

        mock_http.define_singleton_method(:request) do |req|
          captured_body = JSON.parse(req.body) rescue req.body
          captured_headers["Authorization"] = req["Authorization"]
          fake_response
        end
        mock_http
      }

      Net::HTTP.stub(:new, stub_proc) do
        if block.arity > 0
          result = @provider.chat_completion(
            messages: @valid_messages,
            response_format: { type: "json_object" },
            max_tokens: 500,
            temperature: 0.2
          )
          block.call(result, captured_body, captured_headers)
        else
          block.call
        end
      end
    end

    def with_env(hash)
      old_vals = {}
      hash.each do |k, v|
        old_vals[k] = ENV[k]
        ENV[k] = v
      end
      yield
    ensure
      old_vals.each { |k, v| ENV[k] = v }
    end
  end
end
