# frozen_string_literal: true

require "json"
require_relative "llm_provider"
require_relative "errors"

module Ai
  # Deterministic local LLM provider for offline development and automated testing.
  # Explicitly models structured catalog recommendation without external API calls.
  class DevLlmProvider < LlmProvider
    MODEL_ID = "dev-catalog-v1"

    attr_reader :model_id

    def initialize(model: nil)
      super()
      @model_id = model.presence || MODEL_ID
    end

    def model
      @model_id
    end

    # Same signature as the real providers; the offline provider ignores the generation settings.
    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil) # rubocop:disable Lint/UnusedMethodArgument
      raise ValidationError, "Messages array cannot be empty" if messages.blank?

      last_user_message = messages.reverse.find { |m| (m[:role] || m["role"]).to_s == "user" }
      raw_content = (last_user_message&.dig(:content) || last_user_message&.dig("content")).to_s

      # Parse product context from <catalog_context> block
      product_lines = []
      if raw_content =~ /<catalog_context>\s*(.*?)\s*<\/catalog_context>/m
        context_body = $1
        product_lines = context_body.strip.split("\n").compact_blank
      end

      recommended_ids = []
      descriptions = []

      product_lines.each do |line|
        if line =~ /ID:\s*(\d+)\s*\|\s*([^|]+)\s*\|\s*([^|]+)/
          pid = $1.to_i
          title = $2.strip
          price_str = $3.strip
          recommended_ids << pid
          descriptions << "#{title} (#{price_str})"
        end
      end

      if recommended_ids.any?
        text = "Here are our top catalog recommendations:\n\n" + descriptions.map { |d| "- #{d}" }.join("\n") + "\n\nFeel free to add any item directly to your cart!"
      else
        text = "I'm sorry, but we don't currently have products matching that request in our store catalog. Would you like to check our other categories?"
      end

      response_payload = {
        "message" => text,
        "recommended_product_ids" => recommended_ids,
      }

      Response.new(
        content: response_payload.to_json,
        raw_content: response_payload.to_json,
        model: @model_id,
        usage: { "prompt_tokens" => 50, "completion_tokens" => 50, "total_tokens" => 100 }
      )
    end
  end
end
