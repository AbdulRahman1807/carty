# app/services/address_validator.rb
# frozen_string_literal: true

# Country-aware address validation service.
# Decoupled from courier delivery serviceability, ensuring valid postal addresses
# can be stored, validated, and updated without artificial domestic-only restrictions.
class AddressValidator
  Result = Struct.new(:valid, :errors, keyword_init: true) do
    def valid?
      valid
    end
  end

  class << self
    def validate(address_data)
      data = normalize_data(address_data)
      errors = []

      # 1. Country
      country_code = data["country"].to_s.strip.upcase.presence || "IN"
      metadata = AddressMetadata.for_country(country_code)

      # 2. Full Name
      full_name = data["full_name"].to_s.strip
      if full_name.blank?
        errors << "Full name can't be blank"
      elsif full_name.length < 2
        errors << "Full name must be at least 2 characters"
      elsif full_name.length > 100
        errors << "Full name must not exceed 100 characters"
      end

      # 3. Street Address
      street = data["address"].presence || data["address_line_1"]
      street = street.to_s.strip
      if street.blank?
        errors << "Street address can't be blank"
      elsif street.length < 3
        errors << "Street address must be at least 3 characters"
      elsif street.length > 255
        errors << "Street address must not exceed 255 characters"
      end

      # 4. City / Locality (Flexible, unrestricted manual entry)
      city = data["city"].to_s.strip
      if city.blank?
        errors << "City can't be blank"
      elsif city.length < 2
        errors << "City must be at least 2 characters"
      elsif city.length > 100
        errors << "City must not exceed 100 characters"
      end

      # 5. State / Administrative Subdivision
      state = data["state"].to_s.strip
      if metadata[:subdivision_required]
        if state.blank?
          sub_label = metadata[:subdivision_label] || "State"
          errors << "#{sub_label} can't be blank"
        elsif state.length < 2
          errors << "#{metadata[:subdivision_label] || 'State'} is too short"
        end
      end

      # 6. Postal Code / PIN / ZIP
      postal_code = (data["postal_code"].presence || data["zip_code"]).to_s.strip
      postal_label = metadata[:postal_label] || "Postal code"

      if metadata[:postal_required] && postal_code.blank?
        errors << "#{postal_label} can't be blank"
      elsif postal_code.present? && metadata[:postal_regex].present?
        unless postal_code.match?(metadata[:postal_regex])
          if country_code == "IN"
            errors << "Invalid 6-digit postal code format. PIN code must be a valid 6-digit Indian postal code"
          else
            errors << "Invalid #{postal_label} format for #{metadata[:name] || country_code}"
          end
        end
      end

      # 7. Phone Number
      raw_phone = (data["phone_number"].presence || data["phone"]).to_s.strip
      digits_only = raw_phone.gsub(/\D/, "")

      if raw_phone.blank?
        errors << "Phone number can't be blank"
      elsif country_code == "IN"
        clean_indian_digits = raw_phone.start_with?("+91") ? digits_only[2..] : digits_only
        unless clean_indian_digits.to_s.match?(/\A[6-9]\d{9}\z/)
          errors << "Phone number must be a valid 10-digit Indian mobile number"
        end
      else
        unless digits_only.match?(/\A[1-9]\d{6,14}\z/)
          errors << "Phone number must be a valid international phone number with country dialing code"
        end
      end

      # 8. Optional Email Validation (guest checkouts)
      email = data["email"].to_s.strip
      if email.present? && !email.match?(URI::MailTo::EMAIL_REGEXP)
        errors << "Email address is invalid"
      end

      Result.new(valid: errors.empty?, errors: errors)
    end

    private

    def normalize_data(raw_data)
      return {} if raw_data.blank?

      if raw_data.is_a?(String)
        begin
          parsed = JSON.parse(raw_data)
          return parsed.is_a?(Hash) ? parsed.stringify_keys : {}
        rescue JSON::ParserError
          return {}
        end
      end

      if raw_data.respond_to?(:to_unsafe_h)
        raw_data.to_unsafe_h.stringify_keys
      elsif raw_data.respond_to?(:to_h)
        raw_data.to_h.stringify_keys
      else
        {}
      end
    end
  end
end
