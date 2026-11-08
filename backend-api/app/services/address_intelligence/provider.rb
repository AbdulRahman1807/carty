# frozen_string_literal: true

module AddressIntelligence
  # Base provider class defining the interface for address intelligence integrations.
  # Implementations must be non-blocking and fail-open.
  class Provider
    def name
      self.class.name.demodulize
    end

    # Validates and standardizes an address.
    # Must never raise an exception out to callers; handle API errors and return a Result.
    def validate_and_standardize(address_data)
      raise NotImplementedError, "#{self.class.name} must implement #validate_and_standardize"
    end

    # Returns autocomplete suggestions for text query.
    # Returns an array of suggestion hashes.
    def autocomplete(query, country_code: "IN", session_token: nil)
      raise NotImplementedError, "#{self.class.name} must implement #autocomplete"
    end

    # Returns geocode coordinates (latitude, longitude, accuracy) or nil.
    def geocode(address_data)
      raise NotImplementedError, "#{self.class.name} must implement #geocode"
    end

    # Indicates if the provider has necessary API credentials/configuration to operate.
    def configured?
      true
    end
  end
end
