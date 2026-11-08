# frozen_string_literal: true

module AddressIntelligence
  # Amazon Location Service provider adapter.
  # Integrates with AWS Location Place Indexes (powered by Esri or HERE).
  # Operates non-blocking: when AWS credentials or place index are unconfigured,
  # it returns :unable_to_verify rather than claiming the address was confirmed.
  class AmazonLocationProvider < Provider
    def configured?
      ENV["AWS_LOCATION_PLACE_INDEX"].present? && ENV["AWS_REGION"].present?
    end

    def validate_and_standardize(address_data)
      raw = (address_data || {}).stringify_keys
      return unable_to_verify_result(raw, "Amazon Location Service is not configured") unless configured?

      if defined?(Aws::LocationService::Client)
        call_aws_search_place_index(raw)
      else
        unable_to_verify_result(raw, "aws-sdk-locationservice gem is not loaded")
      end
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::AmazonLocation] API error: #{e.message}")
      unable_to_verify_result(raw, "AWS Location error: #{e.message}")
    end

    def autocomplete(query, country_code: "IN", session_token: nil)
      _ = session_token
      return fallback_mock.autocomplete(query, country_code: country_code) unless configured?

      if defined?(Aws::LocationService::Client)
        call_aws_autocomplete(query, country_code)
      else
        fallback_mock.autocomplete(query, country_code: country_code)
      end
    rescue StandardError => e
      Rails.logger.warn("[AddressIntelligence::AmazonLocation] Autocomplete error: #{e.message}")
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
          configured: configured?,
          external_provider_error: true,
          error_message: message,
        },
        messages: [message],
      )
    end

    def call_aws_search_place_index(raw)
      client = Aws::LocationService::Client.new(region: ENV.fetch("AWS_REGION", nil))
      index_name = ENV.fetch("AWS_LOCATION_PLACE_INDEX", nil)

      text = [
        raw["address"].presence || raw["address_line_1"],
        raw["city"],
        raw["state"],
        raw["postal_code"],
        raw["country"],
      ].compact_blank.join(", ")

      resp = client.search_place_index_for_text(
        index_name: index_name,
        text: text,
        max_results: 1,
      )

      result = resp.results&.first
      return unable_to_verify_result(raw, "No matching place found in AWS Location index") unless result

      place = result.place
      point = place.geometry.point # [longitude, latitude]

      standardized = {
        "address_line_1" => place.address_number ? "#{place.address_number} #{place.street}" : (raw["address"].presence || raw["address_line_1"]),
        "address_line_2" => raw["address_line_2"],
        "landmark" => raw["landmark"], # preserve customer-entered landmark
        "city" => place.municipality || raw["city"],
        "state" => place.region || raw["state"],
        "postal_code" => place.postal_code || raw["postal_code"],
        "country" => place.country || raw["country"],
      }.compact

      geo = point ? { latitude: point[1].to_f, longitude: point[0].to_f, accuracy: "amazon_location_point" } : nil

      Result.new(
        valid: true,
        verdict: :confirmed,
        standardized_address: standardized,
        original_address: raw,
        differences: {},
        geocode: geo,
        provider: name,
        metadata: {
          interpolated: place.interpolated == true,
        },
      )
    end

    def call_aws_autocomplete(query, country_code)
      client = Aws::LocationService::Client.new(region: ENV.fetch("AWS_REGION", nil))
      resp = client.search_place_index_for_suggestions(
        index_name: ENV.fetch("AWS_LOCATION_PLACE_INDEX", nil),
        text: query,
        filter_countries: [country_code.upcase],
        max_results: 5,
      )

      (resp.results || []).map do |sug|
        {
          place_id: sug.place_id || "aws_#{SecureRandom.hex(6)}",
          description: sug.text,
          main_text: sug.text.split(",").first.strip,
          secondary_text: sug.text.split(",")[1..].join(",").strip,
          provider: name,
        }
      end
    end
  end
end
