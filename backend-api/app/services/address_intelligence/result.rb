# frozen_string_literal: true

module AddressIntelligence
  # Standardized result object returned by address intelligence providers
  # for validation, standardization, and geocoding operations.
  class Result
    attr_reader :valid, :verdict, :standardized_address, :original_address,
                :differences, :geocode, :provider, :metadata, :messages

    def initialize(
      valid: true,
      verdict: :plausible,
      standardized_address: {},
      original_address: {},
      differences: {},
      geocode: nil,
      provider: "MockProvider",
      metadata: {},
      messages: []
    )
      @valid = valid
      @verdict = verdict.to_sym
      @standardized_address = standardized_address || {}
      @original_address = original_address || {}
      @differences = differences || {}
      @geocode = geocode
      @provider = provider.to_s
      @metadata = metadata || {}
      @messages = Array(messages)
    end

    def valid?
      @valid
    end

    def confirmed?
      @verdict == :confirmed
    end

    def able_to_verify?
      @verdict != :unable_to_verify
    end

    def verified_geocoded?
      !@geocode.nil? && @geocode[:verified] == true
    end

    def has_corrections?
      @differences.any?
    end

    def to_h
      {
        valid: @valid,
        verdict: @verdict,
        standardized_address: @standardized_address,
        original_address: @original_address,
        differences: @differences,
        geocode: @geocode,
        provider: @provider,
        metadata: @metadata,
        messages: @messages,
      }
    end

    def as_json(options = nil)
      to_h.as_json(options)
    end
  end
end
