# frozen_string_literal: true

require "test_helper"

module Ai
  class GroqLlmProviderTest < ActiveSupport::TestCase
    setup do
      @api_key = "gsk_test_groq_secret_key_12345"
      @provider = GroqLlmProvider.new(api_key: @api_key)
      @valid_messages = [
        { role: "system", content: "You are a helpful shopping assistant. Respond in valid JSON." },
        { role: "user", content: "Do you have coffee grinders in json?" },
      ]
    end

    test "initializes with default configuration" do
      provider = GroqLlmProvider.new(api_key: @api_key)

      assert_equal "openai/gpt-oss-120b", provider.model
      assert_equal 10.0, provider.connect_timeout
      assert_equal 25.0, provider.read_timeout
      assert_equal "https://api.groq.com/openai/v1", provider.api_base
    end

    test "initializes with custom configuration options" do
      provider = GroqLlmProvider.new(
        api_key: @api_key,
        model: "llama-3.3-70b-versatile",
        connect_timeout: 4.0,
        read_timeout: 18.0,
        api_base: "https://custom-groq-proxy.internal/v1"
      )

      assert_equal "llama-3.3-70b-versatile", provider.model
      assert_equal 4.0, provider.connect_timeout
      assert_equal 18.0, provider.read_timeout
      assert_equal "https://custom-groq-proxy.internal/v1", provider.api_base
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
      provider_without_key = GroqLlmProvider.new(api_key: nil)

      # An OpenAI key is never sent to Groq.
      with_env("LLM_API_KEY" => nil, "GROQ_API_KEY" => nil, "OPENAI_API_KEY" => "sk-openai") do
        error = assert_raises ConfigurationError do
          provider_without_key.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq API key is missing/i, error.message)
      end
    end

    test "successfully returns Response with content and usage on HTTP 200" do
      llm_response_json = {
        id: "chatcmpl-groq-test-123",
        object: "chat.completion",
        created: 1700000000,
        model: "openai/gpt-oss-120b",
        choices: [
          {
            index: 0,
            message: {
              role: "assistant",
              content: "{\"message\":\"Yes, we have manual burr coffee grinders in stock!\",\"recommended_product_ids\":[17]}",
            },
            finish_reason: "stop",
          },
        ],
        usage: {
          prompt_tokens: 110,
          completion_tokens: 42,
          total_tokens: 152,
        },
      }.to_json

      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = llm_response_json

      stub_request_and_assert(fake_response) do |res, requested_body, headers|
        assert_instance_of LlmProvider::Response, res
        assert_equal "{\"message\":\"Yes, we have manual burr coffee grinders in stock!\",\"recommended_product_ids\":[17]}", res.content
        assert_equal "openai/gpt-oss-120b", res.model
        assert_equal 152, res.usage[:total_tokens]
        assert_equal 110, res.usage[:prompt_tokens]
        assert_equal 42, res.usage[:completion_tokens]
        assert_equal res.usage, @provider.last_usage

        # Verify outgoing payload
        assert_equal "openai/gpt-oss-120b", requested_body["model"]
        assert_equal 2, requested_body["messages"].length
        assert_equal "Bearer #{@api_key}", headers["Authorization"]
      end
    end

    test "raises AuthenticationError on HTTP 401 response" do
      fake_response = Net::HTTPUnauthorized.new("1.1", "401", "Unauthorized")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { error: { message: "Invalid API Key" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises AuthenticationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq authentication failed with HTTP 401/i, error.message)
      end
    end

    test "raises RateLimitError on HTTP 429 response and includes retry-after" do
      fake_response = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
      fake_response.instance_variable_set(:@read, true)
      fake_response["retry-after"] = "12"
      fake_response.body = { error: { message: "Rate limit exceeded" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises RateLimitError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq rate limit exceeded \(HTTP 429\) - Retry after 12s/i, error.message)
      end
    end

    test "raises TransientError on HTTP 500 server error" do
      fake_response = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = "Internal Server Error"

      stub_request_and_assert(fake_response) do
        error = assert_raises TransientError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq API server error \(HTTP 500\)/i, error.message)
      end
    end

    test "raises EmbeddingError on unexpected HTTP status (e.g. 400 Bad Request)" do
      fake_response = Net::HTTPBadRequest.new("1.1", "400", "Bad Request")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { error: { message: "Invalid request payload" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises EmbeddingError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq API request failed with HTTP 400/i, error.message)
      end
    end

    test "raises ValidationError on empty message content in 200 response" do
      response_json = {
        choices: [{ message: { content: "" } }],
      }.to_json

      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = response_json

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/empty message content/i, error.message)
      end
    end

    test "raises ValidationError on malformed JSON body in 200 response" do
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = "not a json string"

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Failed to parse Groq response JSON/i, error.message)
      end
    end

    test "raises TransientError on network timeouts" do
      mock_http = Object.new
      def mock_http.use_ssl=(val); end
      def mock_http.open_timeout=(val); end
      def mock_http.read_timeout=(val); end
      mock_http.define_singleton_method(:request) do |_|
        raise Net::ReadTimeout, "Execution expired"
      end

      Net::HTTP.stub(:new, ->(*_) { mock_http }) do
        error = assert_raises TransientError do
          @provider.chat_completion(messages: @valid_messages)
        end
        assert_match(/Groq API request timed out/i, error.message)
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
