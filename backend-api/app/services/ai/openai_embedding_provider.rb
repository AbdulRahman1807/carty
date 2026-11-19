# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require_relative "embedding_provider"
require_relative "errors"

module Ai
  # Concrete OpenAI embedding provider using text-embedding-3-small, asked for the app's dimension (384).
  # Uses Ruby's standard library Net::HTTP with strict timeouts, non-finite element validation,
  # and detailed error categorization.
  class OpenaiEmbeddingProvider < EmbeddingProvider
    DEFAULT_MODEL = "text-embedding-3-small"
    DEFAULT_DIMENSIONS = 384 # text-embedding-3 models return any requested size
    DEFAULT_CONNECT_TIMEOUT = 5.0
    DEFAULT_READ_TIMEOUT = 15.0

    attr_reader :model, :dimensions, :connect_timeout, :read_timeout, :api_base, :last_usage

    def initialize(
      api_key: nil,
      model: nil,
      dimensions: nil,
      connect_timeout: nil,
      read_timeout: nil,
      api_base: nil
    )
      super()
      cfg = defined?(::Ai.configuration) ? ::Ai.configuration : nil
      @api_key = api_key
      openai_model = (cfg&.embedding_provider == "openai" ? cfg.embedding_model : nil) || ENV["OPENAI_EMBEDDING_MODEL"].presence
      @model = model.presence || openai_model.presence || DEFAULT_MODEL
      @dimensions = dimensions || (cfg&.embedding_provider == "openai" ? cfg.embedding_dimensions : nil) || DEFAULT_DIMENSIONS
      @connect_timeout = (connect_timeout || (cfg&.embedding_provider == "openai" ? cfg.embedding_connect_timeout : nil) || ENV["OPENAI_CONNECT_TIMEOUT"] || DEFAULT_CONNECT_TIMEOUT).to_f
      @read_timeout = (read_timeout || (cfg&.embedding_provider == "openai" ? cfg.embedding_read_timeout : nil) || ENV["OPENAI_READ_TIMEOUT"] || DEFAULT_READ_TIMEOUT).to_f
      @api_base = api_base.presence || (cfg&.embedding_provider == "openai" ? cfg.embedding_api_base : nil) || ENV["OPENAI_API_BASE"].presence || "https://api.openai.com/v1"
    end

    def model_id
      @model
    end

    def generate_embedding(text, input_type: :query) # rubocop:disable Lint/UnusedMethodArgument
      raise ValidationError, "Input text cannot be blank" if text.blank?

      key = resolve_api_key
      if key.blank?
        raise ConfigurationError, "OpenAI API key is missing. Set EMBEDDING_API_KEY (or OPENAI_API_KEY) environment variable or Rails credentials."
      end

      if key.start_with?("gsk_")
        raise ConfigurationError,
              "The provided key has a 'gsk_' prefix (Groq API key). Groq does not provide text-embedding-3-small embeddings. " \
              "Provide a valid OpenAI API key (starts with 'sk-') or configure EMBEDDING_PROVIDER=dev."
      end

      response = execute_request(text, key)
      parse_and_validate_response(response)
    end

    private

    def resolve_api_key
      cfg = defined?(::Ai.configuration) ? ::Ai.configuration : nil
      @api_key.presence ||
        (cfg&.embedding_provider == "openai" ? cfg.embedding_api_key : nil) ||
        ENV["OPENAI_API_KEY"].presence ||
        Rails.application.credentials.dig(:openai, :api_key)
    end

    def execute_request(text, key)
      uri = URI.join(@api_base.end_with?("/") ? @api_base : "#{@api_base}/", "embeddings")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Content-Type"] = "application/json"
      request["Authorization"] = "Bearer #{key}"
      request.body = JSON.generate({ input: text, model: @model, dimensions: @dimensions })

      begin
        http.request(request)
      rescue Net::OpenTimeout => e
        raise TransientError, "OpenAI connection timed out after #{@connect_timeout}s: #{e.message}"
      rescue Net::ReadTimeout => e
        raise TransientError, "OpenAI read timed out after #{@read_timeout}s: #{e.message}"
      rescue SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, OpenSSL::SSL::SSLError => e
        raise TransientError, "OpenAI network error: #{e.class.name} (#{e.message})"
      end
    end

    def parse_and_validate_response(response)
      status = response.code.to_i

      case status
      when 200
        extract_embedding(response.body)
      when 401, 403
        raise AuthenticationError, "OpenAI authentication failed with HTTP #{status}. Verify API key configuration."
      when 429
        raise RateLimitError, "OpenAI rate limit or quota exceeded (HTTP 429)."
      when 500..599
        raise TransientError, "OpenAI server error (HTTP #{status})."
      else
        error_snippet = sanitize_error_body(response.body)
        raise EmbeddingError, "OpenAI request failed with HTTP #{status}: #{error_snippet}"
      end
    end

    def extract_embedding(body_str)
      parsed = JSON.parse(body_str)
    rescue JSON::ParserError => e
      raise ValidationError, "Malformed JSON received from OpenAI: #{e.message}"
    else
      unless parsed.is_a?(Hash) && parsed["data"].is_a?(Array) && parsed["data"].any?
        raise ValidationError, "Unexpected OpenAI response structure: missing or empty 'data' array"
      end

      @last_usage = parsed["usage"]

      raw_embedding = parsed["data"][0]["embedding"]
      unless raw_embedding.is_a?(Array)
        raise ValidationError, "Embedding payload missing or not an array"
      end

      if raw_embedding.length != @dimensions
        raise ValidationError, "Expected #{@dimensions} dimensions, but OpenAI returned #{raw_embedding.length}"
      end

      validated = raw_embedding.map do |val|
        unless val.is_a?(Numeric) && val.to_f.finite?
          raise ValidationError, "Vector contains non-finite or non-numeric element: #{val.inspect}"
        end
        val.to_f
      end

      validated
    end

    def sanitize_error_body(body)
      return "Empty response body" if body.blank?

      parsed = JSON.parse(body) rescue nil
      if parsed.is_a?(Hash) && parsed.dig("error", "message").present?
        parsed["error"]["message"].to_s.slice(0, 200)
      else
        body.to_s.slice(0, 200)
      end
    end
  end
end
