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

      # Products in the <catalog_context> block, one per "---"-separated entry, as
      # ChatOrchestrationService#format_catalog_context writes them.
      product_blocks = []
      if raw_content =~ /<catalog_context>\s*(.*?)\s*<\/catalog_context>/m
        product_blocks = $1.split(/^---$/)
      end

      recommended_ids = []
      descriptions = []

      product_blocks.each do |block|
        pid = block[/^Product ID:\s*(\d+)/, 1]
        title = block[/^Title:\s*(.+)$/, 1]
        next unless pid && title

        price = block[/^Variants:.*?\((₹[\d,]+(?:\.\d{2})?)/, 1]
        recommended_ids << pid.to_i
        descriptions << (price ? "#{title.strip} (#{price})" : title.strip)
      end

      if recommended_ids.any?
        text = "Here are our top catalog recommendations:\n\n" + descriptions.map { |d| "- #{d}" }.join("\n") + "\n\nFeel free to add any item directly to your cart!"
      else
        text = "I'm sorry, but we don't currently have products matching that request in our store catalog. Would you like to check our other categories?"
      end

      response_payload = {
        "intent" => "product_search",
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
