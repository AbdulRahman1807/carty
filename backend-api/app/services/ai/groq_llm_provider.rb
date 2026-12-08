# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require_relative "llm_provider"
require_relative "errors"

module Ai
  # Concrete Groq LLM completion provider.
  # Explicitly encapsulates Groq API authentication, endpoints, model defaults,
  # strict timeouts, and error mapping to standard Ai error types.
  class GroqLlmProvider < LlmProvider
    DEFAULT_MODEL = "openai/gpt-oss-120b"
    DEFAULT_API_BASE = "https://api.groq.com/openai/v1"
    DEFAULT_MAX_TOKENS = 500
    DEFAULT_TEMPERATURE = 0.2
    DEFAULT_CONNECT_TIMEOUT = 10.0
    DEFAULT_READ_TIMEOUT = 25.0

    attr_reader :model, :connect_timeout, :read_timeout, :api_base, :last_usage

    def initialize(
      api_key: nil,
      model: nil,
      connect_timeout: nil,
      read_timeout: nil,
      api_base: nil
    )
      super()
      cfg = defined?(::Ai.configuration) ? ::Ai.configuration : nil
      @api_key = api_key.presence || (cfg&.llm_provider == "groq" ? cfg.llm_api_key : nil) || ENV["GROQ_API_KEY"].presence || ENV["OPENAI_API_KEY"].presence
      @model = model.presence || (cfg&.llm_provider == "groq" ? cfg.llm_model : nil) || ENV["GROQ_CHAT_MODEL"].presence || DEFAULT_MODEL
      @connect_timeout = (connect_timeout || (cfg&.llm_provider == "groq" ? cfg.llm_connect_timeout : nil) || ENV["GROQ_CONNECT_TIMEOUT"] || DEFAULT_CONNECT_TIMEOUT).to_f
      @read_timeout = (read_timeout || (cfg&.llm_provider == "groq" ? cfg.llm_read_timeout : nil) || ENV["GROQ_READ_TIMEOUT"] || DEFAULT_READ_TIMEOUT).to_f
      @api_base = api_base.presence || (cfg&.llm_provider == "groq" ? cfg.llm_api_base : nil) || ENV["GROQ_API_BASE"].presence || DEFAULT_API_BASE
      @last_usage = nil
    end

    def model_id
      @model
    end

    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      raise ValidationError, "Messages array cannot be empty" if messages.blank?

      key = resolve_api_key
      if key.blank?
        raise ConfigurationError, "Groq API key is missing. Set LLM_API_KEY or GROQ_API_KEY environment variable."
      end

      response = execute_request(
        messages: messages,
        key: key,
        response_format: response_format,
        max_tokens: max_tokens || DEFAULT_MAX_TOKENS,
        temperature: temperature || DEFAULT_TEMPERATURE
      )

      parse_and_validate_response(response)
    end

    private

    def resolve_api_key
      @api_key.presence
    end

    def execute_request(messages:, key:, response_format:, max_tokens:, temperature:)
      uri = URI.join(@api_base.end_with?("/") ? @api_base : "#{@api_base}/", "chat/completions")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      req = Net::HTTP::Post.new(uri.request_uri)
      req["Content-Type"] = "application/json"
      req["Authorization"] = "Bearer #{key}"

      body = {
        model: @model,
        messages: messages,
        max_tokens: max_tokens,
        temperature: temperature,
      }
      body[:response_format] = response_format if response_format.present?

      req.body = body.to_json

      begin
        http.request(req)
      rescue Net::OpenTimeout, Net::ReadTimeout => e
        raise TransientError, "Groq API request timed out: #{e.message}"
      rescue Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError, OpenSSL::SSL::SSLError => e
        raise TransientError, "Groq API network connection failed: #{e.message}"
      end
    end

    def parse_and_validate_response(response)
      case response
      when Net::HTTPSuccess
        handle_success(response)
      when Net::HTTPUnauthorized
        raise AuthenticationError, "Groq authentication failed with HTTP 401. Verify API key configuration."
      when Net::HTTPTooManyRequests
        retry_after = response["retry-after"]
        msg = "Groq rate limit exceeded (HTTP 429)"
        msg += " - Retry after #{retry_after}s" if retry_after.present?
        raise RateLimitError.new(msg, retry_after: retry_after.to_f.positive? ? retry_after.to_f : nil)
      when Net::HTTPServerError
        raise TransientError, "Groq API server error (HTTP #{response.code}): #{response.body&.slice(0, 300)}"
      else
        raise EmbeddingError, "Groq API request failed with HTTP #{response.code}: #{response.body&.slice(0, 300)}"
      end
    end

    def handle_success(response)
      payload = JSON.parse(response.body)

      content = payload.dig("choices", 0, "message", "content")
      if content.blank?
        raise ValidationError, "Groq response contained empty message content"
      end

      # Track token usage metrics if provided
      if (usage = payload["usage"])
        @last_usage = {
          prompt_tokens: usage["prompt_tokens"].to_i,
          completion_tokens: usage["completion_tokens"].to_i,
          total_tokens: usage["total_tokens"].to_i,
        }
      end

      Response.new(
        content: content,
        raw_content: content,
        model: payload["model"] || @model,
        usage: @last_usage
      )
    rescue JSON::ParserError => e
      raise ValidationError, "Failed to parse Groq response JSON: #{e.message}"
    end
  end
end
