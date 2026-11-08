# frozen_string_literal: true

require "net/http"
require "json"

module AddressIntelligence
  # OpenStreetMap Nominatim provider adapter.
  # Provides open-source geocoding and reverse geocoding.
  # Operates non-blocking: when the service is unreachable or returns empty results,
  # it returns :unable_to_verify rather than claiming confirmation.
  class NominatimProvider < Provider
    DEFAULT_ENDPOINT = "https://nominatim.openstreetmap.org"

    def base_url
      ENV["NOMINATIM_BASE_URL"].presence || DEFAULT_ENDPOINT
    end

    def validate_and_standardize(address_data)
      raw = (address_data || {}).stringify_keys
      country = AddressMetadata.normalize_country_code(raw["country"])

      query = [
        raw["address"].presence || raw["address_line_1"],
        raw["city"],
        raw["state"],
        raw["postal_code"],
        raw["country"],
      ].compact_blank.join(", ")

      uri = URI("#{base_url}/search")
      uri.query = URI.encode_www_form(
        q: query,
        format: "json",
        addressdetails: 1,
        limit: 1,
        countrycodes: country.downcase,
      )

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = 2
      http.read_timeout = 3

      req = Net::HTTP::Get.new(uri.request_uri, {
        "User-Agent" => "Carty-Ecommerce-AddressValidator/1.0",
        "Accept" => "application/json",
      })

      response = http.request(req)
      unless response.is_a?(Net::HTTPSuccess)
        return unable_to_verify_result(raw, "Nominatim returned HTTP #{response.code}")
      end

      results = JSON.parse(response.body)
      first = results.first
      unless first
        return unable_to_verify_result(raw, "No matching address found in OpenStreetMap")
      end

      addr_details = first["address"] || {}
      geo = {
        latitude: first["lat"].to_f,
        longitude: first["lon"].to_f,
        accuracy: first["type"] || "nominatim",
      }

      standardized = {
        "address_line_1" => raw["address"].presence || raw["address_line_1"],
        "address_line_2" => raw["address_line_2"],
        "landmark" => raw["landmark"], # preserve customer-entered landmark
        "city" => addr_details["city"] || addr_details["town"] || addr_details["village"] || raw["city"],
        "state" => addr_details["state"] || raw["state"],
        "postal_code" => addr_details["postcode"] || raw["postal_code"],
        "country" => country,
      }.compact

      Result.new(
        valid: true,
        verdict: :confirmed,
        standardized_address: standardized,
        original_address: raw,
        differences: {},
        geocode: geo,
        provider: name,
        metadata: {
          osm_id: first["osm_id"],
          display_name: first["display_name"],
        },
      )
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::Nominatim] Lookup error: #{e.message}")
      unable_to_verify_result(raw, "Nominatim service error: #{e.message}")
    end

    def autocomplete(query, country_code: "IN", session_token: nil)
      _ = session_token
      uri = URI("#{base_url}/search")
      uri.query = URI.encode_www_form(
        q: query,
        format: "json",
        limit: 5,
        countrycodes: country_code.downcase,
      )

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = 2
      http.read_timeout = 2

      req = Net::HTTP::Get.new(uri.request_uri, {
        "User-Agent" => "Carty-Ecommerce-AddressValidator/1.0",
        "Accept" => "application/json",
      })

      response = http.request(req)
      return fallback_mock.autocomplete(query, country_code: country_code) unless response.is_a?(Net::HTTPSuccess)

      results = JSON.parse(response.body)
      results.map do |res|
        parts = res["display_name"].to_s.split(",")
        {
          place_id: "osm_#{res['osm_id']}",
          description: res["display_name"],
          main_text: parts.first&.strip || res["display_name"],
          secondary_text: parts[1..]&.join(",")&.strip || "",
          provider: name,
        }
      end
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::Nominatim] Autocomplete error: #{e.message}")
      fallback_mock.autocomplete(query, country_code: country_code)
    end

    def geocode(address_data)
      res = validate_and_standardize(address_data)
      res.geocode
    end

    private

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
          external_provider_error: true,
          error_message: message,
        },
        messages: [message],
      )
    end
  end
end
