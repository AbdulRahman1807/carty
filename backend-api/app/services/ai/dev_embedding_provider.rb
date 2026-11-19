# frozen_string_literal: true

require "digest"
require_relative "embedding_provider"
require_relative "errors"

module Ai
  # Deterministic local embedding provider for offline development and automated testing.
  # Explicitly models semantic vector retrieval without external network calls.
  # Catalog-agnostic: tokenizes words and maps tokens deterministically into the vector space.
  class DevEmbeddingProvider < EmbeddingProvider
    MODEL_ID = "dev-keyword-v1"
    DIMENSIONS = 384

    KEYWORD_MAP = {
      "jacket" => 0,
      "jeans" => 1,
      "denim" => 1,
      "shoe" => 2,
      "running" => 2,
      "sneaker" => 2,
      "footwear" => 2,
      "watch" => 3,
      "smart" => 3,
      "lamp" => 4,
      "shirt" => 5,
      "cotton" => 5,
      "yoga" => 6,
      "mat" => 6,
      "fitness" => 6,
      "headphone" => 7,
    }.freeze

    attr_reader :model_id, :dimensions

    def initialize(model: nil, dimensions: nil)
      super()
      @model_id = model.presence || MODEL_ID
      @dimensions = dimensions || DIMENSIONS
    end

    def generate_embedding(text, input_type: :query) # rubocop:disable Lint/UnusedMethodArgument
      raise ValidationError, "Input text cannot be blank" if text.blank?

      vec = Array.new(@dimensions, 0.0)
      lowered = text.to_s.downcase

      matched_index = nil
      KEYWORD_MAP.each do |keyword, idx|
        if lowered.match?(/\b#{Regexp.escape(keyword)}\b/)
          matched_index = idx
          break
        end
      end

      if matched_index
        vec[matched_index] = 1.0
      else
        # Catalog-agnostic deterministic token hashing into dimensions 8..(@dimensions - 1)
        # Guarantees process-independent repeatability across all platforms (no Ruby String#hash seed).
        tokens = lowered.scan(/[a-z0-9]{2,}/)
        if tokens.any?
          tokens.each do |tok|
            h = Digest::SHA256.hexdigest(tok)[0..7].to_i(16)
            dim = 8 + (h % (@dimensions - 8))
            vec[dim] = 1.0
          end
        else
          h = Digest::SHA256.hexdigest(lowered)[0..7].to_i(16)
          dim = 8 + (h % (@dimensions - 8))
          vec[dim] = 1.0
        end
      end

      # Normalize vector to unit length if multiple dimensions are active
      norm = Math.sqrt(vec.sum { |v| v * v })
      if norm > 1.0
        vec.map! { |v| (v / norm).round(6) }
      end

      vec
    end
  end
end
