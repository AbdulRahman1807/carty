# frozen_string_literal: true

# Format checks for a delivery address (PIN/postal code, phone, email, street, city, state),
# by country (AddressMetadata). Returns the problems as messages; an empty list means valid.
# Presence of the street and postal code is checked by OrderPlacement.
module ShippingAddressValidation
  module_function

  def errors(addr)
    errs = []
    return errs if addr.blank?

    country = addr["country"].to_s.strip.upcase.presence || "IN"
    meta = AddressMetadata.for_country(country)

    zip = (addr["zip_code"] || addr["postal_code"]).to_s.strip
    if zip.present?
      unless AddressMetadata.postal_valid?(country, zip)
        if country == "IN"
          errs << "Invalid 6-digit postal code format. PIN code must be a valid 6-digit Indian postal code"
        else
          errs << "Invalid #{meta[:postal_label] || 'postal code'} format for #{meta[:name] || country}"
        end
      end
    end

    raw_phone = (addr["phone"] || addr["phone_number"]).to_s.strip
    if raw_phone.present?
      unless AddressMetadata.phone_valid?(country, raw_phone)
        if country == "IN"
          errs << "Phone number must be a valid 10-digit Indian mobile number"
        else
          errs << "Phone number is invalid for #{meta[:name] || country}"
        end
      end
    end

    email = addr["email"].to_s.strip
    if email.present? && !email.match?(URI::MailTo::EMAIL_REGEXP)
      errs << "Email address is invalid"
    end

    street = addr["address"].to_s.strip
    if street.present? && street.length < 3
      errs << "Street address must be at least 3 characters"
    end

    city = addr["city"].to_s.strip
    if city.present? && city.length < 2
      errs << "City is required"
    end

    state = addr["state"].to_s.strip
    if meta[:subdivision_required] && state.present? && state.length < 2
      errs << "#{meta[:subdivision_label] || 'State'} is required"
    # An Indian state or union territory that isn't one of the 36 can't be a place of supply, so the
    # GST on the order would not be split into CGST/SGST or IGST.
    elsif country == "IN" && state.present? && GstCalculator.normalize_state(state).nil?
      errs << "State or union territory not recognised"
    end

    errs
  end
end
