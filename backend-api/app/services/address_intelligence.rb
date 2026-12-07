# frozen_string_literal: true

# Top-level orchestrator for Address Intelligence in Carty.
# Manages provider selection (Mock, Google Address Validation, Nominatim),
# enforces non-blocking fail-open execution, and ensures customer-entered addresses
# and landmarks are always preserved.
module AddressIntelligence
  class << self
    def provider(store = nil)
      configured_name = fetch_provider_name(store)

      case configured_name.to_s.downcase
      when "google", "google_address_validation"
        @google_provider ||= GoogleAddressValidationProvider.new
      when "nominatim", "osm"
        @nominatim_provider ||= NominatimProvider.new
      else
        unless configured_name.to_s.casecmp?("mock")
          Rails.logger.warn("[AddressIntelligence] Unknown provider #{configured_name.inspect}; using the offline mock.")
        end
        @mock_provider ||= MockProvider.new
      end
    end

    def validate_and_standardize(address_data, store = nil)
      provider(store).validate_and_standardize(address_data)
    rescue StandardError => e
      Rails.logger.error("[AddressIntelligence] validate_and_standardize error: #{e.message}. Using safe fallback.")
      MockProvider.new.validate_and_standardize(address_data)
    end

    def autocomplete(query, country_code: "IN", session_token: nil, store: nil)
      provider(store).autocomplete(query, country_code: country_code, session_token: session_token)
    rescue StandardError => e
      Rails.logger.error("[AddressIntelligence] autocomplete error: #{e.message}. Using safe fallback.")
      MockProvider.new.autocomplete(query, country_code: country_code)
    end

    def geocode(address_data, store = nil)
      provider(store).geocode(address_data)
    rescue StandardError => e
      Rails.logger.error("[AddressIntelligence] geocode error: #{e.message}.")
      nil
    end

    def provider_info(store = nil)
      p = provider(store)
      {
        provider: p.name,
        configured: p.configured?,
        fallback_active: !p.configured? && p.name != "MockProvider",
      }
    end

    def reset_providers!
      @google_provider = nil
      @nominatim_provider = nil
      @mock_provider = nil
    end

    private

    def fetch_provider_name(store = nil)
      org = store || (defined?(Current) ? Current.store : nil)
      biz = org&.business_settings.is_a?(Hash) ? org.business_settings : {}
      biz["address_intelligence_provider"].presence || ENV["ADDRESS_INTELLIGENCE_PROVIDER"].presence || "mock"
    end
  end
end
