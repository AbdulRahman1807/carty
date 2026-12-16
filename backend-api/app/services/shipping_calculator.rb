# app/services/shipping_calculator.rb
# frozen_string_literal: true

class ShippingCalculator
  DEFAULT_FLAT_RATE = BigDecimal("50.00")
  DEFAULT_FREE_SHIPPING_THRESHOLD = BigDecimal("999.00")
  DEFAULT_REMOTE_SURCHARGE = BigDecimal("100.00")
  DEFAULT_REMOTE_ZONES = [
    "Andaman and Nicobar Islands",
    "Ladakh",
    "Lakshadweep",
  ].freeze
  DEFAULT_UNSERVICEABLE_PINCODES = %w[000000 999999].freeze

  CalculationResult = Struct.new(
    :shipping_fee,
    :free_shipping,
    :rule_applied,
    :serviceable,
    :error_message,
    :details,
    :logistics_tier,
    :estimated_delivery_days,
    :estimated_delivery_label,
    keyword_init: true
  )

  class << self
    def flat_rate
      @flat_rate || Rails.application.config.x.shipping&.dig(:flat_rate) || DEFAULT_FLAT_RATE
    end

    def flat_rate=(val)
      @flat_rate = val ? BigDecimal(val.to_s) : nil
    end

    def free_shipping_threshold
      @free_shipping_threshold || Rails.application.config.x.shipping&.dig(:free_shipping_threshold) || DEFAULT_FREE_SHIPPING_THRESHOLD
    end

    def free_shipping_threshold=(val)
      @free_shipping_threshold = val ? BigDecimal(val.to_s) : nil
    end

    def remote_surcharge
      @remote_surcharge || Rails.application.config.x.shipping&.dig(:remote_surcharge) || DEFAULT_REMOTE_SURCHARGE
    end

    def remote_surcharge=(val)
      @remote_surcharge = val ? BigDecimal(val.to_s) : nil
    end

    def remote_zones
      @remote_zones || Rails.application.config.x.shipping&.dig(:remote_zones) || DEFAULT_REMOTE_ZONES
    end

    def remote_zones=(val)
      @remote_zones = val
    end

    def unserviceable_pincodes
      @unserviceable_pincodes || Rails.application.config.x.shipping&.dig(:unserviceable_pincodes) || DEFAULT_UNSERVICEABLE_PINCODES
    end

    def unserviceable_pincodes=(val)
      @unserviceable_pincodes = val
    end

    def reset_configuration!
      @flat_rate = nil
      @free_shipping_threshold = nil
      @remote_surcharge = nil
      @remote_zones = nil
      @unserviceable_pincodes = nil
    end

    # Validates serviceability for a given address
    # Address can be a Hash, ActionController::Parameters, JSON string, or nil.
    def serviceability(address, organization = nil)
      addr = normalize_address(address)
      return { serviceable: true, error_message: nil } if addr.blank?

      country = addr["country"].to_s.strip.upcase.presence || "IN"
      unless AddressMetadata.delivery_supported?(country, organization)
        c_name = AddressMetadata.country_name(country)
        return {
          serviceable: false,
          error_message: "Shipping is currently only available within India. Delivery to #{c_name} is not available.",
        }
      end

      pincode = extract_pincode(addr)
      if pincode.blank?
        return {
          serviceable: false,
          error_message: "Postal code is required for delivery",
        }
      end

      if country == "IN"
        # Validate 6-digit Indian postal code format
        unless pincode.match?(/\A[1-9]\d{5}\z/)
          return {
            serviceable: false,
            error_message: "Invalid 6-digit postal code format: #{pincode}",
          }
        end

        # Check blacklist/unserviceable areas
        if unserviceable_pin?(pincode, organization)
          return {
            serviceable: false,
            error_message: "Sorry, we don't deliver to PIN code #{pincode} yet",
          }
        end
      else
        unless AddressMetadata.postal_valid?(country, pincode)
          return {
            serviceable: false,
            error_message: "Invalid postal code format for #{AddressMetadata.country_name(country)}: #{pincode}",
          }
        end
      end

      { serviceable: true, error_message: nil }
    end

    # The store's shipping rates: its own settings, else the deployment defaults.
    def rates_for(organization = nil)
      store_biz = store_settings(organization)
      {
        flat_rate: store_biz["shipping_flat_rate"].present? ? BigDecimal(store_biz["shipping_flat_rate"].to_s) : BigDecimal(flat_rate.to_s),
        free_shipping_threshold: store_biz["free_shipping_threshold"].present? ? BigDecimal(store_biz["free_shipping_threshold"].to_s) : free_shipping_threshold&.then { |t| BigDecimal(t.to_s) },
        remote_surcharge: store_biz["remote_surcharge"].present? ? BigDecimal(store_biz["remote_surcharge"].to_s) : BigDecimal(remote_surcharge.to_s),
      }
    end

    # The delivery times quoted to shoppers, as #calculate gives them for each kind of address.
    def delivery_times(organization = nil)
      store_biz = store_settings(organization)
      %i[standard remote].index_with { |tier| delivery_sla_for_tier(tier, store_biz)[:days] }
    end

    # Shipping before the delivery address is known, for the cart: the same rule as #calculate
    # for a standard address (free at or above a threshold the store set, else the flat rate).
    # A remote-area surcharge, if any, is added at checkout once the address is known.
    def estimate(subtotal:, organization: nil)
      subtotal_bd = BigDecimal(subtotal.to_s).round(2, BigDecimal::ROUND_HALF_UP)
      rates = rates_for(organization)
      threshold = rates[:free_shipping_threshold]&.positive? ? rates[:free_shipping_threshold] : nil
      free = !threshold.nil? && subtotal_bd >= threshold

      {
        shipping_fee: free ? BigDecimal("0") : rates[:flat_rate].round(2, BigDecimal::ROUND_HALF_UP),
        free_shipping: free,
        free_shipping_threshold: threshold,
        free_shipping_remaining: threshold && [threshold - subtotal_bd, BigDecimal("0")].max,
      }
    end

    # Authoritative calculation of shipping fee based on subtotal and address
    def calculate(subtotal:, address: nil, organization: nil)
      subtotal_bd = BigDecimal(subtotal.to_s).round(2, BigDecimal::ROUND_HALF_UP)
      addr = normalize_address(address)

      # 1. Serviceability check
      svc = serviceability(addr, organization)
      unless svc[:serviceable]
        return CalculationResult.new(
          shipping_fee: BigDecimal("0.00"),
          free_shipping: false,
          rule_applied: "unserviceable_location",
          serviceable: false,
          error_message: svc[:error_message],
          details: { reason: svc[:error_message] },
          logistics_tier: :unserviceable,
          estimated_delivery_days: nil,
          estimated_delivery_label: "Unserviceable"
        )
      end

      # 2. If no address or empty address provided, default fee is 0.00
      if addr.blank? || !has_location_data?(addr)
        return CalculationResult.new(
          shipping_fee: BigDecimal("0.00"),
          free_shipping: false,
          rule_applied: "no_address_provided",
          serviceable: true,
          error_message: nil,
          details: { note: "Shipping calculated when delivery address is provided" },
          logistics_tier: :standard,
          estimated_delivery_days: nil,
          estimated_delivery_label: "Standard Delivery (estimate calculated at checkout)",
        )
      end

      state = addr["state"].to_s.strip
      tier = resolve_logistics_tier(state)

      store_biz = store_settings(organization)
      sla = delivery_sla_for_tier(tier, store_biz)

      rates = rates_for(organization)
      effective_flat_rate = rates[:flat_rate]
      effective_threshold = rates[:free_shipping_threshold]
      effective_surcharge = rates[:remote_surcharge]

      # 3. Check for Free Shipping Threshold
      if effective_threshold.present? && effective_threshold > 0 && subtotal_bd >= effective_threshold
        return CalculationResult.new(
          shipping_fee: BigDecimal("0.00"),
          free_shipping: true,
          rule_applied: "free_shipping_threshold",
          serviceable: true,
          error_message: nil,
          details: {
            threshold: effective_threshold,
            subtotal: subtotal_bd,
          },
          logistics_tier: tier,
          estimated_delivery_days: sla[:days],
          estimated_delivery_label: sla[:label],
        )
      end

      # 4. Regional rules (e.g. Remote zones like Andaman & Nicobar, Ladakh, Lakshadweep)
      if remote_zone?(state)
        total_fee = (effective_flat_rate + effective_surcharge).round(2, BigDecimal::ROUND_HALF_UP)
        return CalculationResult.new(
          shipping_fee: total_fee,
          free_shipping: false,
          rule_applied: "regional_remote_zone",
          serviceable: true,
          error_message: nil,
          details: {
            zone: state,
            base_rate: effective_flat_rate,
            surcharge: effective_surcharge,
          },
          logistics_tier: :remote,
          estimated_delivery_days: sla[:days],
          estimated_delivery_label: sla[:label],
        )
      end

      # 5. Standard flat rate
      CalculationResult.new(
        shipping_fee: effective_flat_rate.round(2, BigDecimal::ROUND_HALF_UP),
        free_shipping: false,
        rule_applied: "standard_flat_rate",
        serviceable: true,
        error_message: nil,
        details: {
          rate: effective_flat_rate,
          free_shipping_threshold: effective_threshold,
        },
        logistics_tier: tier,
        estimated_delivery_days: sla[:days],
        estimated_delivery_label: sla[:label],
      )
    end

    private

    # Not served: the deployment's placeholder PINs, or a PIN the store listed (a whole PIN, or the
    # start of one to rule out an area).
    def unserviceable_pin?(pincode, organization)
      return true if unserviceable_pincodes.include?(pincode)

      Array(store_settings(organization)["unserviceable_pincodes"]).any? do |entry|
        prefix = entry.to_s.strip
        prefix.present? && pincode.start_with?(prefix)
      end
    end

    def store_settings(organization)
      store = organization || (defined?(Current) ? Current.store : nil)
      store&.business_settings.is_a?(Hash) ? store.business_settings : {}
    end

    def normalize_address(address)
      return {} if address.blank?

      if address.is_a?(String)
        begin
          parsed = JSON.parse(address)
          return parsed.is_a?(Hash) ? parsed.stringify_keys : {}
        rescue JSON::ParserError
          return {}
        end
      end

      if address.respond_to?(:to_unsafe_h)
        address.to_unsafe_h.stringify_keys
      elsif address.respond_to?(:to_h)
        address.to_h.stringify_keys
      else
        {}
      end
    end

    def extract_pincode(addr)
      code = addr["zip_code"] || addr["zip"] || addr["pincode"] || addr["postal_code"]
      code.to_s.strip
    end

    def has_location_data?(addr)
      addr["zip_code"].present? || addr["pincode"].present? ||
        addr["state"].present? || addr["city"].present? || addr["address"].present?
    end

    # Whether the state is one of the store's remote zones, named in full or by its code ("LA" is Ladakh).
    def remote_zone?(state)
      return false if state.blank?

      names = [state, GstCalculator.normalize_state(state)].compact
      remote_zones.any? { |zone| names.any? { |name| zone.casecmp?(name) } }
    end

    def resolve_logistics_tier(state)
      remote_zone?(state) ? :remote : :standard
    end

    def delivery_sla_for_tier(tier, store_biz = {})
      case tier
      when :remote
        days = store_biz["remote_delivery_days"].presence || "5-8 business days"
        { days: days, label: "Remote Area Delivery (estimated #{days})" }
      else
        days = store_biz["standard_delivery_days"].presence || "3-5 business days"
        { days: days, label: "Standard Delivery (estimated #{days})" }
      end
    end
  end
end
