# frozen_string_literal: true

require_relative "embedding_provider"
require_relative "errors"

module Ai
  # Mock embedding provider for test suite and local offline development.
  # Guarantees zero external network calls while allowing comprehensive test assertions.
  class FakeEmbeddingProvider < EmbeddingProvider
    attr_accessor :dimensions, :responses, :calls, :error_to_raise, :default_vector, :model_id

    def initialize(dimensions: ::Ai::Configuration::DEFAULT_EMBEDDING_DIMENSIONS, default_vector: nil, model_id: "fake-embedding-v1")
      super()
      @dimensions = dimensions
      @model_id = model_id
      @default_vector = default_vector || Array.new(dimensions) { |i| ((i + 1) * 0.0001).round(6) }
      @responses = {}
      @calls = []
      @error_to_raise = nil
    end

    def generate_embedding(text, input_type: :query) # rubocop:disable Lint/UnusedMethodArgument
      raise ValidationError, "Input text cannot be blank" if text.blank?

      @calls << text

      if @error_to_raise
        err = @error_to_raise
        # Allow one-time errors if a proc is not provided
        @error_to_raise = nil unless err.is_a?(Proc)
        raise(err.is_a?(Proc) ? err.call : err)
      end

      vector = @responses[text] || @default_vector
      validate_vector(vector)
      vector
    end

    def record_response(text, vector)
      @responses[text] = vector
    end

    def call_count
      @calls.length
    end

    def reset!
      @calls.clear
      @responses.clear
      @error_to_raise = nil
    end

    private

    def validate_vector(vector)
      unless vector.is_a?(Array)
        raise ValidationError, "Vector must be an array"
      end

      if vector.length != @dimensions
        raise ValidationError, "Expected #{@dimensions} dimensions, got #{vector.length}"
      end

      vector.each do |val|
        unless val.is_a?(Numeric) && val.to_f.finite?
          raise ValidationError, "Vector contains non-finite or non-numeric element: #{val.inspect}"
        end
      end
    end
  end
end
