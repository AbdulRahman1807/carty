# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require_relative "llm_provider"
require_relative "errors"

module Ai
  # Concrete OpenAI LLM completion provider using gpt-4o-mini.
  # Employs Ruby standard library Net::HTTP with strict connect/read timeouts,
  # rate-limit detection, token accounting, and structured JSON parsing.
  class OpenaiLlmProvider < LlmProvider
    DEFAULT_MODEL = "gpt-4o-mini"
    DEFAULT_MAX_TOKENS = 500
    DEFAULT_TEMPERATURE = 0.2
    DEFAULT_CONNECT_TIMEOUT = 5.0
    DEFAULT_READ_TIMEOUT = 15.0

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
      @api_key = api_key
      openai_model = (cfg&.llm_provider == "openai" ? cfg.llm_model : nil) || ENV["OPENAI_CHAT_MODEL"].presence
      @model = model.presence || openai_model.presence || DEFAULT_MODEL
      @connect_timeout = (connect_timeout || (cfg&.llm_provider == "openai" ? cfg.llm_connect_timeout : nil) || ENV["OPENAI_CONNECT_TIMEOUT"] || DEFAULT_CONNECT_TIMEOUT).to_f
      @read_timeout = (read_timeout || (cfg&.llm_provider == "openai" ? cfg.llm_read_timeout : nil) || ENV["OPENAI_READ_TIMEOUT"] || DEFAULT_READ_TIMEOUT).to_f
      @api_base = api_base.presence || (cfg&.llm_provider == "openai" ? cfg.llm_api_base : nil) || ENV["OPENAI_API_BASE"].presence || "https://api.openai.com/v1"
      @last_usage = nil
    end

    def model_id
      @model
    end

    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      raise ValidationError, "Messages array cannot be empty" if messages.blank?

      key = resolve_api_key
      if key.blank?
        raise ConfigurationError, "OpenAI API key is missing. Set LLM_API_KEY (or OPENAI_API_KEY) environment variable or Rails credentials."
      end

      if key.start_with?("gsk_")
        raise ConfigurationError,
              "LLM_PROVIDER is configured as 'openai', but the provided key has a 'gsk_' prefix (Groq API key). " \
              "Set LLM_PROVIDER=groq or provide a valid OpenAI key starting with 'sk-'."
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
      cfg = defined?(::Ai.configuration) ? ::Ai.configuration : nil
      @api_key.presence ||
        (cfg&.llm_provider == "openai" ? cfg.llm_api_key : nil) ||
        ENV["OPENAI_API_KEY"].presence ||
        Rails.application.credentials.dig(:openai, :api_key)
    end

    def execute_request(messages:, key:, response_format:, max_tokens:, temperature:)
      uri = URI.join(@api_base.end_with?("/") ? @api_base : "#{@api_base}/", "chat/completions")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Content-Type"] = "application/json"
      request["Authorization"] = "Bearer #{key}"

      body_payload = {
        model: @model,
        messages: messages,
        max_tokens: max_tokens,
        temperature: temperature,
      }
      body_payload[:response_format] = response_format if response_format.present?

      request.body = JSON.generate(body_payload)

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
        extract_content(response.body)
      when 401, 403
        raise AuthenticationError, "OpenAI authentication failed with HTTP #{status}. Verify API key configuration."
      when 429
        retry_after = response["retry-after"].to_f
        raise RateLimitError.new("OpenAI rate limit or quota exceeded (HTTP 429).", retry_after: (retry_after if retry_after.positive?))
      when 500..599
        raise TransientError, "OpenAI server error (HTTP #{status})."
      else
        error_snippet = sanitize_error_body(response.body)
        raise EmbeddingError, "OpenAI chat completion request failed with HTTP #{status}: #{error_snippet}"
      end
    end

    def extract_content(body_str)
      parsed = JSON.parse(body_str)
    rescue JSON::ParserError => e
      raise ValidationError, "Malformed JSON received from OpenAI: #{e.message}"
    else
      unless parsed.is_a?(Hash) && parsed["choices"].is_a?(Array) && parsed["choices"].any?
        raise ValidationError, "Unexpected OpenAI response structure: missing or empty 'choices' array"
      end

      choice = parsed["choices"][0]
      content = choice.dig("message", "content")

      if content.blank?
        raise ValidationError, "OpenAI response message content was empty"
      end

      @last_usage = parsed["usage"]

      Response.new(
        content: content,
        raw_content: content,
        model: parsed["model"] || @model,
        usage: @last_usage
      )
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
