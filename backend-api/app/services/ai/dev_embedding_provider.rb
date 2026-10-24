# frozen_string_literal: true

require_relative "embedding_provider"
require_relative "errors"

module Ai
  # Deterministic local embedding provider for offline development and automated testing.
  # Explicitly models semantic vector retrieval without external network calls.
  class DevEmbeddingProvider < EmbeddingProvider
    MODEL_ID = "dev-keyword-v1"
    DIMENSIONS = 1536

    KEYWORD_MAP = {
      "jacket" => 0,
      "leather" => 0,
      "jeans" => 1,
      "denim" => 1,
      "shoe" => 2,
      "running" => 2,
      "sneaker" => 2,
      "footwear" => 2,
      "watch" => 3,
      "smart" => 3,
      "lamp" => 4,
      "desk" => 4,
      "light" => 4,
      "shirt" => 5,
      "cotton" => 5,
      "yoga" => 6,
      "mat" => 6,
      "fitness" => 6,
      "headphone" => 7,
      "wireless" => 7,
      "audio" => 7
    }.freeze

    attr_reader :model_id, :dimensions

    def initialize(model: nil, dimensions: nil)
      @model_id = model.presence || MODEL_ID
      @dimensions = dimensions || DIMENSIONS
    end

    def generate_embedding(text)
      raise ValidationError, "Input text cannot be blank" if text.blank?

      vec = Array.new(@dimensions, 0.0)
      lowered = text.to_s.downcase

      matched_index = nil
      KEYWORD_MAP.each do |keyword, idx|
        if lowered.include?(keyword)
          matched_index = idx
          break
        end
      end

      # If no keyword matched, use a deterministic hash-based dimension
      matched_index ||= (lowered.hash.abs % 8)
      vec[matched_index] = 1.0
      vec
    end
  end
end
