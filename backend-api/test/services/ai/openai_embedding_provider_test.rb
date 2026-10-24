# frozen_string_literal: true

require "test_helper"

module Ai
  class OpenaiEmbeddingProviderTest < ActiveSupport::TestCase
    setup do
      @api_key = "sk-test-secret-key-12345"
      @provider = OpenaiEmbeddingProvider.new(api_key: @api_key)
      @valid_1536_vector = Array.new(1536) { |i| (i * 0.0001).round(6) }
    end

    test "raises ConfigurationError when API key is completely missing" do
      provider_without_key = OpenaiEmbeddingProvider.new(api_key: nil)

      # Ensure ENV and credentials don't supply a key in this test
      with_env("OPENAI_API_KEY" => nil) do
        error = assert_raises ConfigurationError do
          provider_without_key.generate_embedding("Test product document")
        end
        assert_match(/OpenAI API key is missing/i, error.message)
      end
    end

    test "raises ValidationError when input text is blank" do
      assert_raises ValidationError do
        @provider.generate_embedding("")
      end

      assert_raises ValidationError do
        @provider.generate_embedding("   \n\t  ")
      end
    end

    test "generates valid 1536-dimensional float vector on successful 200 response" do
      response_body = {
        object: "list",
        data: [
          {
            object: "embedding",
            index: 0,
            embedding: @valid_1536_vector
          }
        ],
        model: "text-embedding-3-small",
        usage: { prompt_tokens: 10, total_tokens: 10 }
      }.to_json

      fake_http_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_http_response.instance_variable_set(:@read, true)
      fake_http_response.body = response_body

      stub_request_and_assert(fake_http_response) do |result, requested_body, headers|
        assert_equal 1536, result.length
        assert_equal @valid_1536_vector.first, result.first
        assert_equal @valid_1536_vector.last, result.last
        assert(result.all? { |v| v.is_a?(Float) && v.finite? })

        # Check request payload and headers
        assert_equal "text-embedding-3-small", requested_body["model"]
        assert_equal "Sample document", requested_body["input"]
        assert_equal "Bearer #{@api_key}", headers["Authorization"]
      end
    end

    test "raises ValidationError on dimension mismatch" do
      wrong_dim_vector = [0.1, 0.2, 0.3]
      response_body = {
        data: [{ embedding: wrong_dim_vector }]
      }.to_json

      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = response_body

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.generate_embedding("Sample document")
        end
        assert_match(/Expected 1536 dimensions, but OpenAI returned 3/i, error.message)
      end
    end

    test "raises ValidationError when vector contains non-finite values like NaN or Infinity" do
      nan_vector = Array.new(1536) { 0.1 }
      nan_vector[10] = "NaN" # JSON parse can produce NaN/Infinity depending on payload

      # Simulate non-numeric element
      fake_response = Net::HTTPSuccess.new("1.1", "200", "OK")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { data: [{ embedding: nan_vector }] }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises ValidationError do
          @provider.generate_embedding("Sample document")
        end
        assert_match(/non-finite or non-numeric/i, error.message)
      end
    end

    test "raises AuthenticationError on HTTP 401 and does not leak API key" do
      fake_response = Net::HTTPUnauthorized.new("1.1", "401", "Unauthorized")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { error: { message: "Incorrect API key provided" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises AuthenticationError do
          @provider.generate_embedding("Sample document")
        end
        assert_match(/authentication failed with HTTP 401/i, error.message)
        refute_includes error.message, @api_key
      end
    end

    test "raises RateLimitError on HTTP 429" do
      fake_response = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
      fake_response.instance_variable_set(:@read, true)
      fake_response.body = { error: { message: "Rate limit reached" } }.to_json

      stub_request_and_assert(fake_response) do
        error = assert_raises RateLimitError do
          @provider.generate_embedding("Sample document")
        end
        assert_match(/rate limit or quota exceeded/i, error.message)
      end
    end

    test "raises TransientError on HTTP 500 and 503" do
      [500, 503].each do |code|
        fake_response = Net::HTTPInternalServerError.new("1.1", code.to_string, "Server Error") rescue Net::HTTPResponse.new("1.1", code.to_s, "Server Error")
        fake_response.instance_variable_set(:@read, true)
        fake_response.body = "Internal Server Error"

        stub_request_and_assert(fake_response) do
          error = assert_raises TransientError do
            @provider.generate_embedding("Sample document")
          end
          assert_match(/server error \(HTTP #{code}\)/i, error.message)
        end
      end
    end

    test "raises TransientError on Net::OpenTimeout and Net::ReadTimeout" do
      Net::HTTP.stub(:new, ->(*_) {
        mock_http = Minitest::Mock.new
        mock_http.expect(:use_ssl=, nil, [true])
        mock_http.expect(:open_timeout=, nil, [Numeric])
        mock_http.expect(:read_timeout=, nil, [Numeric])
        mock_http.expect(:request, nil) { raise Net::ReadTimeout.new("Request timed out") }
        mock_http
      }) do
        error = assert_raises TransientError do
          @provider.generate_embedding("Sample document")
        end
        assert_match(/timed out/i, error.message)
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
          result = @provider.generate_embedding("Sample document")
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
