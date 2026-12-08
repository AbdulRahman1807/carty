# frozen_string_literal: true

module Ai
  module Errors; end

  # Base error class for all AI embedding pipeline errors.
  class EmbeddingError < StandardError; end

  # Raised when required credentials (API key) or configuration is missing.
  class ConfigurationError < EmbeddingError; end

  # Raised when the external provider rejects credentials (HTTP 401, 403).
  class AuthenticationError < EmbeddingError; end

  # Raised when external provider rate limits are hit (HTTP 429). retry_after is the provider's
  # Retry-After in seconds, when it sent one.
  class RateLimitError < EmbeddingError
    attr_reader :retry_after

    def initialize(message = nil, retry_after: nil)
      super(message)
      @retry_after = retry_after
    end
  end

  # Raised for transient network, socket, timeout, or 5xx server errors.
  class TransientError < EmbeddingError; end

  # Raised when external provider response is malformed, missing, non-finite,
  # or has invalid dimensions.
  class ValidationError < EmbeddingError; end
end
