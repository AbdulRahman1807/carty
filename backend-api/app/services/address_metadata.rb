# app/services/address_metadata.rb
# frozen_string_literal: true

# Google libaddressinput-compliant international address and subdivision metadata.
# Serves as the authoritative source of country definitions, administrative subdivisions,
# postal-code formats, and international dialing rules across Carty.
#
# Licensing & Attribution:
#   - Address formatting rules, format strings (%fmt), and field requirements
#     derived from Google libaddressinput (Copyright 2014 Google Inc., Apache 2.0).
#   - Country codes and administrative subdivisions adhere to ISO 3166-1 and ISO 3166-2.
#
# Metadata is decoupled from application code and loaded from config/address_metadata.json.
# Updates can be made directly to the JSON file on disk and are automatically picked up
# at runtime on the next request via file-mtime tracking without requiring server restarts
# or code redeployments.
class AddressMetadata
  DEFAULT_DELIVERY_COUNTRIES = %w[IN].freeze
  METADATA_PATH = Rails.root.join("config/address_metadata.json")

  class << self
    def dataset
      current_mtime = File.exist?(METADATA_PATH) ? File.mtime(METADATA_PATH).to_i : 0
      if @dataset.nil? || @dataset_mtime != current_mtime
        @dataset = load_dataset
        @dataset_mtime = current_mtime
      end
      @dataset
    end

    def reload!
      @dataset = nil
      @dataset_mtime = nil
      dataset
    end

    def all_countries(store = nil)
      supported_destinations = supported_delivery_countries(store)

      dataset.values.map do |country|
        country.merge(delivery_supported: supported_destinations.include?(country[:code]))
      end.sort_by { |c| [c[:code] == "IN" ? 0 : 1, c[:name]] }
    end

    def for_country(code, store = nil)
      normalized_code = normalize_country_code(code)
      country = dataset[normalized_code] || default_international_fallback(normalized_code)
      supported_destinations = supported_delivery_countries(store)

      country.merge(delivery_supported: supported_destinations.include?(country[:code]))
    end

    def supported_delivery_countries(store = nil)
      org = store || (defined?(Current) ? Current.store : nil)
      biz = org&.business_settings.is_a?(Hash) ? org.business_settings : {}

      configured = biz["supported_shipping_countries"]
      if configured.is_a?(Array) && configured.any?
        configured.map(&:to_s).map(&:upcase)
      else
        DEFAULT_DELIVERY_COUNTRIES
      end
    end

    def delivery_supported?(country_code, store = nil)
      code = normalize_country_code(country_code)
      supported_delivery_countries(store).include?(code)
    end

    def normalize_country_code(code)
      code.to_s.strip.upcase.presence || "IN"
    end

    def country_name(code)
      dataset.dig(normalize_country_code(code), :name) || code.to_s.upcase
    end

    def postal_valid?(country_code, postal_code)
      meta = for_country(country_code)
      clean = postal_code.to_s.strip
      return false if meta[:postal_required] && clean.blank?
      return true if clean.blank? && !meta[:postal_required]

      if meta[:postal_regex].present?
        clean.match?(meta[:postal_regex])
      else
        true
      end
    end

    def phone_valid?(country_code, phone_number)
      meta = for_country(country_code)
      clean = phone_number.to_s.strip
      return false if clean.blank?

      code = normalize_country_code(country_code)
      if code == "IN"
        digits = clean.gsub(/\D/, "")
        clean_digits = clean.start_with?("+91") ? digits[2..] : digits
        clean_digits.to_s.match?(/\A[6-9]\d{9}\z/)
      elsif meta[:phone_regex].present?
        clean.match?(meta[:phone_regex]) || clean.gsub(/\D/, "").match?(/\A[1-9]\d{6,14}\z/)
      else
        clean.gsub(/\D/, "").length.between?(7, 15)
      end
    end

    # Format an address hash according to Google libaddressinput format template (%fmt)
    # Supported tokens:
    #   %N - Name
    #   %O - Organization
    #   %A - Street address
    #   %C - City / Locality
    #   %S - State / Province / Administrative area
    #   %Z - Postal Code / PIN / ZIP
    #   %K - Country Name
    #   %n - Newline
    def format_address(address_hash)
      return "" if address_hash.blank?

      addr = address_hash.respond_to?(:with_indifferent_access) ? address_hash.with_indifferent_access : address_hash
      country_code = normalize_country_code(addr[:country] || addr["country"])
      meta = for_country(country_code)

      fmt = meta[:fmt].presence || "%N%n%O%n%A%n%C, %S %Z%n%K"

      name = addr[:full_name].presence || addr[:name] || addr["full_name"] || addr["name"]
      org = addr[:organization].presence || addr[:company] || addr["organization"] || addr["company"]

      street_1 = addr[:address_line_1].presence || addr[:address] || addr["address_line_1"] || addr["address"]
      street_2 = addr[:address_line_2].presence || addr["address_line_2"]
      landmark = addr[:landmark].presence || addr["landmark"]

      lines = [street_1, street_2]
      if landmark.present?
        landmark_str = landmark.to_s.strip
        lines << (landmark_str.match?(/\A(near|opp|opposite|behind|beside|adjacent to)\b/i) ? landmark_str : "Near #{landmark_str}")
      end
      street = lines.compact_blank.join(", ")

      city = addr[:city].presence || addr["city"]
      state = addr[:state].presence || addr[:province] || addr[:region] || addr["state"] || addr["province"] || addr["region"]
      postal = addr[:postal_code].presence || addr[:zip_code] || addr[:pin_code] || addr["postal_code"] || addr["zip_code"] || addr["pin_code"]
      country = meta[:name] || country_code

      formatted = fmt.dup
      formatted.gsub!("%N", name.to_s)
      formatted.gsub!("%O", org.to_s)
      formatted.gsub!("%A", street.to_s)
      formatted.gsub!("%C", city.to_s)
      formatted.gsub!("%S", state.to_s)
      formatted.gsub!("%Z", postal.to_s)
      formatted.gsub!("%K", country.to_s)

      # Handle newlines and clean up empty tokens/lines/extraneous commas
      lines_result = formatted.split("%n").map do |line|
        line.gsub(/\A\s*,\s*/, "")
            .gsub(/\s*,\s*\z/, "")
            .gsub(/\s*,\s*,/, ",")
            .strip
      end.compact_blank

      lines_result.join("\n")
    end

    private

    def load_dataset
      raw = if File.exist?(METADATA_PATH)
        JSON.parse(File.read(METADATA_PATH))
      else
        {}
      end

      processed = {}
      raw.each do |code, item|
        next if code.to_s.start_with?("_")

        code_str = code.to_s.upcase
        subdivisions = (item["subdivisions"] || []).map do |sub|
          { code: sub["code"], name: sub["name"] }
        end

        postal_regex = if item["postal_regex"].present?
          begin
            Regexp.new(item["postal_regex"])
          rescue RegexpError
            nil
          end
        end

        phone_regex = if item["phone_regex"].present?
          begin
            Regexp.new(item["phone_regex"])
          rescue RegexpError
            nil
          end
        end

        processed[code_str] = {
          code: code_str,
          name: item["name"] || code_str,
          phone_code: item["phone_code"] || "+1",
          phone_regex: phone_regex,
          phone_placeholder: item["phone_placeholder"],
          postal_label: item["postal_label"] || "Postal Code",
          postal_regex: postal_regex,
          postal_placeholder: item["postal_placeholder"],
          postal_required: item.key?("postal_required") ? item["postal_required"] : true,
          subdivision_type: item["subdivision_type"] || "region",
          subdivision_label: item["subdivision_label"] || "State / Province",
          subdivision_required: item.key?("subdivision_required") ? item["subdivision_required"] : true,
          fmt: item["fmt"] || "%N%n%O%n%A%n%C, %S %Z%n%K",
          require: item["require"] || "ACSZ",
          delivery_supported: item.key?("delivery_supported") ? item["delivery_supported"] : (code_str == "IN"),
          subdivisions: subdivisions,
        }.freeze
      end

      if processed.empty?
        processed["IN"] = default_india_definition.freeze
      end

      processed.freeze
    end

    def default_india_definition
      {
        code: "IN",
        name: "India",
        phone_code: "+91",
        phone_regex: /\A[6-9]\d{9}\z/,
        phone_placeholder: "98765 43210",
        postal_label: "PIN Code",
        postal_regex: /\A[1-9]\d{5}\z/,
        postal_placeholder: "6-digit PIN code",
        postal_required: true,
        subdivision_type: "state",
        subdivision_label: "State / Union Territory",
        subdivision_required: true,
        fmt: "%N%n%O%n%A%n%C, %S %Z%n%K",
        require: "ACSZ",
        delivery_supported: true,
        subdivisions: [],
      }
    end

    def default_international_fallback(code)
      {
        code: code,
        name: code,
        phone_code: "+1",
        phone_regex: /\A\+?[1-9]\d{6,14}\z/,
        phone_placeholder: "Mobile number",
        postal_label: "Postal Code",
        postal_regex: /\A[A-Z0-9 -]{3,12}\z/i,
        postal_placeholder: "Postal code",
        postal_required: false,
        subdivision_type: "region",
        subdivision_label: "State / Province / Region",
        subdivision_required: false,
        fmt: "%N%n%O%n%A%n%C, %S %Z%n%K",
        require: "AC",
        delivery_supported: false,
        subdivisions: [],
      }
    end
  end

  # Backwards compatibility for any direct COUNTRIES constant access
  COUNTRIES = dataset
end
