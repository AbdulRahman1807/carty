# frozen_string_literal: true

require "net/http"
require "json"

module AddressIntelligence
  # Google Address Validation API provider adapter.
  # Provides rooftop-level address validation, CASS/USPS checking, and geocoding.
  # Operates non-blocking: when the API is unconfigured or unavailable, it returns
  # an :unable_to_verify verdict rather than pretending the address was confirmed.
  class GoogleAddressValidationProvider < Provider
    API_ENDPOINT = "https://addressvalidation.googleapis.com/v1:validateAddress"

    def configured?
      api_key.present?
    end

    def validate_and_standardize(address_data)
      raw = (address_data || {}).stringify_keys
      return unable_to_verify_result(raw, "Google Address Validation API key is not configured") unless configured?

      country = AddressMetadata.normalize_country_code(raw["country"])

      request_body = {
        address: {
          regionCode: country,
          addressLines: [
            raw["address"].presence || raw["address_line_1"],
            raw["address_line_2"],
            raw["landmark"].present? ? "Near #{raw['landmark']}" : nil,
          ].compact_blank,
          locality: raw["city"],
          administrativeArea: raw["state"],
          postalCode: raw["postal_code"].presence || raw["zip_code"],
        },
        enableUspsCass: (country == "US"),
      }

      uri = URI("#{API_ENDPOINT}?key=#{api_key}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 2
      http.read_timeout = 3

      req = Net::HTTP::Post.new(uri.request_uri, { "Content-Type" => "application/json" })
      req.body = request_body.to_json

      response = http.request(req)
      unless response.is_a?(Net::HTTPSuccess)
        return unable_to_verify_result(raw, "Google Address Validation API returned HTTP #{response.code}")
      end

      parsed = JSON.parse(response.body)
      parse_google_response(parsed, raw, country)
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::Google] API failure: #{e.message}")
      unable_to_verify_result(raw, "External verification unavailable: #{e.message}")
    end

    def autocomplete(query, country_code: "IN", session_token: nil)
      return fallback_mock.autocomplete(query, country_code: country_code) unless configured?

      endpoint = "https://maps.googleapis.com/maps/api/place/autocomplete/json"
      params = {
        input: query,
        components: "country:#{country_code.downcase}",
        types: "geocode",
        key: api_key,
      }
      params[:sessiontoken] = session_token if session_token.present?

      uri = URI("#{endpoint}?#{URI.encode_www_form(params)}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 2
      http.read_timeout = 2

      response = http.get(uri.request_uri)
      return fallback_mock.autocomplete(query, country_code: country_code) unless response.is_a?(Net::HTTPSuccess)

      data = JSON.parse(response.body)
      (data["predictions"] || []).first(5).map do |pred|
        {
          place_id: pred["place_id"],
          description: pred["description"],
          main_text: pred.dig("structured_formatting", "main_text") || pred["description"],
          secondary_text: pred.dig("structured_formatting", "secondary_text") || "",
          provider: name,
        }
      end
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::Google] Autocomplete failure: #{e.message}")
      fallback_mock.autocomplete(query, country_code: country_code)
    end

    def geocode(address_data)
      res = validate_and_standardize(address_data)
      res.geocode
    end

    private

    def api_key
      ENV["GOOGLE_MAPS_API_KEY"].presence || ENV["GOOGLE_ADDRESS_VALIDATION_API_KEY"].presence
    end

    def fallback_mock
      @fallback_mock ||= MockProvider.new
    end

    def unable_to_verify_result(raw, message)
      Result.new(
        valid: nil,
        verdict: :unable_to_verify,
        standardized_address: raw,
        original_address: raw,
        differences: {},
        geocode: nil,
        provider: name,
        metadata: {
          configured: configured?,
          external_provider_error: true,
          error_message: message,
        },
        messages: [message],
      )
    end

    def parse_google_response(parsed, raw, country)
      result = parsed["result"] || {}
      verdict_obj = result["verdict"] || {}
      geocode_obj = result.dig("geocode", "location") || {}

      granularity = verdict_obj["validationGranularity"]
      complete = verdict_obj["addressComplete"]

      postal_addr = result.dig("address", "postalAddress") || {}
      lines = postal_addr["addressLines"] || []

      standardized = {
        "address_line_1" => lines[0].presence || raw["address"].presence || raw["address_line_1"],
        "address_line_2" => lines[1].presence || raw["address_line_2"],
        "landmark" => raw["landmark"], # preserve customer-entered landmark
        "city" => postal_addr["locality"].presence || raw["city"],
        "state" => postal_addr["administrativeArea"].presence || raw["state"],
        "postal_code" => postal_addr["postalCode"].presence || raw["postal_code"],
        "country" => postal_addr["regionCode"].presence || country,
      }.compact

      geo = if geocode_obj["latitude"] && geocode_obj["longitude"]
        {
          latitude: geocode_obj["latitude"].to_f,
          longitude: geocode_obj["longitude"].to_f,
          accuracy: granularity || "google_validated",
        }
      end

      verdict = if complete && %w[PREMISE SUB_PREMISE].include?(granularity)
        :confirmed
      elsif complete
        :plausible
      else
        :unconfirmed
      end

      Result.new(
        valid: complete != false,
        verdict: verdict,
        standardized_address: standardized,
        original_address: raw,
        differences: {},
        geocode: geo,
        provider: name,
        metadata: {
          google_granularity: granularity,
          has_unconfirmed_components: verdict_obj["hasUnconfirmedComponents"] == true,
        },
      )
    end
  end
end
