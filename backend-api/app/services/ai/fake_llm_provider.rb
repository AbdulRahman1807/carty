# frozen_string_literal: true

require_relative "llm_provider"
require_relative "errors"

module Ai
  # Mock LLM provider for unit and integration testing.
  # Guarantees zero external network calls while allowing comprehensive test assertions.
  class FakeLlmProvider < LlmProvider
    attr_accessor :responses, :calls, :error_to_raise, :default_response, :model_id

    def initialize(default_response: nil, model_id: "fake-llm-v1")
      @model_id = model_id
      @default_response = default_response || {
        "message" => "Here are the recommended products based on your catalog search.",
        "recommended_product_ids" => []
      }.to_json
      @responses = {}
      @calls = []
      @error_to_raise = nil
    end

    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      raise ValidationError, "Messages array cannot be empty" if messages.blank?

      call_record = {
        messages: messages,
        response_format: response_format,
        max_tokens: max_tokens,
        temperature: temperature
      }
      @calls << call_record

      if @error_to_raise
        err = @error_to_raise
        @error_to_raise = nil unless err.is_a?(Proc)
        raise(err.is_a?(Proc) ? err.call : err)
      end

      # Match response by user message if present
      last_user_msg = messages.reverse.find { |m| (m[:role] || m["role"]).to_s == "user" }
      query_text = (last_user_msg ? (last_user_msg[:content] || last_user_msg["content"]) : "").to_s

      content = if @responses.key?(query_text)
                  @responses[query_text]
                else
                  matched = @responses.find do |pattern, _|
                    if pattern.is_a?(Regexp)
                      query_text.match?(pattern)
                    elsif pattern.is_a?(String)
                      query_text.include?(pattern)
                    end
                  end
                  matched ? matched[1] : @default_response
                end
      content_str = content.is_a?(Hash) ? content.to_json : content.to_s

      Response.new(
        content: content_str,
        raw_content: content_str,
        model: "mock-gpt-4o-mini",
        usage: { "prompt_tokens" => 50, "completion_tokens" => 30, "total_tokens" => 80 }
      )
    end

    def record_response(query_text, response)
      @responses[query_text] = response
    end

    def call_count
      @calls.length
    end

    def reset!
      @calls.clear
      @responses.clear
      @error_to_raise = nil
    end
  end
end
