# frozen_string_literal: true

# Checks a store's business settings (organizations.business_settings) before they are saved:
# amounts and rates, GST state and registration, invoice and credit note numbering, cash on
# delivery, returns, delivery estimates and staff emails. Every problem found is reported, in the
# order of the settings screen. Settings that are not set are not checked.
#
#   validates_with BusinessSettingsValidator
#
# Reads the whole store, not only its settings: the GST state must agree with the GSTIN in the
# storefront configuration, and invoice prefixes are locked once documents have been issued.
class BusinessSettingsValidator < ActiveModel::Validator
  # PIN codes the store can't deliver to: each entry is a whole PIN or the start of one (3 to 6 digits).
  MAX_UNSERVICEABLE_PINCODES = 500
  MAX_ORDER_NOTIFICATION_EMAILS = 5

  PREFIX_FORMAT = /\A[A-Za-z0-9]{1,4}\z/
  PIN_FORMAT = /\A[1-9]\d{2,5}\z/
  MAX_RETURN_WINDOW_DAYS = 90
  MAX_DELIVERY_TEXT_LENGTH = 40

  AMOUNT_KEYS = %w[shipping_flat_rate free_shipping_threshold remote_surcharge].freeze
  PREFIX_KEYS = %w[invoice_prefix credit_note_prefix].freeze
  DELIVERY_TEXT_KEYS = %w[standard_delivery_days remote_delivery_days].freeze

  def validate(record)
    settings = record.business_settings
    return if settings.blank?

    problems = settings.is_a?(Hash) ? problems_in(record, settings) : ["must be a JSON object"]
    problems.each { |problem| record.errors.add(:business_settings, problem) }
  end

  private

  def problems_in(record, settings)
    [
      amount_problems(settings),
      tax_rate_problems(settings),
      shipping_tax_method_problems(settings["shipping_tax_method"]),
      gst_state_problems(record, settings["gst_state"]),
      prefix_problems(record, settings),
      invoice_series_lock_problems(record),
      cod_limit_problems(settings["cod_max_order_value"]),
      return_window_problems(settings),
      delivery_text_problems(settings),
      unserviceable_pincode_problems(settings),
      notification_email_problems(settings),
    ].flatten
  end

  def amount_problems(settings)
    AMOUNT_KEYS.filter_map do |key|
      next if !settings.key?(key) || Inr.valid_amount?(settings[key])

      "#{key} must be a non-negative amount with at most two decimals"
    end
  end

  def tax_rate_problems(settings)
    return [] unless settings.key?("tax_rate")

    value = settings["tax_rate"]
    rate = BigDecimal(value.to_s, exception: false)
    problems = []
    problems << "tax_rate must be between 0.0 and 1.0" if rate.nil? || rate.negative? || rate > 1
    problems << "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)" if !value.nil? && !GstCalculator.allowed_rate?(value)
    problems
  end

  def shipping_tax_method_problems(method)
    return [] if method.blank? || GstCalculator::SHIPPING_TAX_METHODS.include?(method.to_s)

    ["shipping_tax_method must be one of #{GstCalculator::SHIPPING_TAX_METHODS.join(', ')}"]
  end

  def gst_state_problems(record, state)
    return [] if state.blank?

    configured_state = GstCalculator.normalize_state(state)
    gstin_state = GstCalculator.gstin_state(record)
    if configured_state.nil?
      ["gst_state must be a valid Indian state or union territory"]
    elsif gstin_state && !gstin_state.casecmp?(configured_state)
      ["gst_state (#{configured_state}) does not match the state of the GSTIN (#{gstin_state})"]
    else
      []
    end
  end

  def prefix_problems(record, settings)
    problems = PREFIX_KEYS.filter_map do |key|
      next if settings[key].blank? || settings[key].to_s.match?(PREFIX_FORMAT)

      "#{key} must be 1 to 4 letters or digits"
    end
    if InvoiceSequence.prefix_for(record, "invoice") == InvoiceSequence.prefix_for(record, "credit_note")
      problems << "credit_note_prefix must differ from invoice_prefix"
    end
    problems
  end

  # GST requires one consistent series per financial year: once a document has been numbered
  # this financial year, its prefix can only change from the next one (1 April).
  def invoice_series_lock_problems(record)
    return [] unless record.persisted? && record.will_save_change_to_business_settings?

    previous = Organization.new(business_settings: record.business_settings_in_database)
    fiscal_year = InvoiceSequence.fiscal_year_for(Time.current)
    InvoiceSequence::DOCUMENT_TYPES.filter_map do |document_type, config|
      next if InvoiceSequence.prefix_for(previous, document_type) == InvoiceSequence.prefix_for(record, document_type)
      next unless InvoiceSequence.where(org_id: record.id, document_type: document_type, fiscal_year: fiscal_year).where("last_number > 0").exists?

      "#{config[:setting]} can't change during financial year #{fiscal_year} because documents have already been issued in this series; it can be changed from 1 April"
    end
  end

  def cod_limit_problems(limit)
    return [] if limit.blank?

    amount = BigDecimal(limit.to_s, exception: false)
    return [] if Inr.valid_amount?(limit) && amount.positive?

    ["cod_max_order_value must be a positive amount with at most two decimals, or blank for no limit"]
  end

  def return_window_problems(settings)
    return [] unless settings.key?("return_window_days")

    days = Integer(settings["return_window_days"].to_s, 10, exception: false)
    return [] unless days.nil? || days.negative? || days > MAX_RETURN_WINDOW_DAYS

    ["return_window_days must be a whole number between 0 and #{MAX_RETURN_WINDOW_DAYS}"]
  end

  def delivery_text_problems(settings)
    DELIVERY_TEXT_KEYS.filter_map do |key|
      value = settings[key]
      next unless value.present? && (!value.is_a?(String) || value.strip.length > MAX_DELIVERY_TEXT_LENGTH)

      "#{key} must be short text such as \"3-5 business days\" (at most #{MAX_DELIVERY_TEXT_LENGTH} characters)"
    end
  end

  def unserviceable_pincode_problems(settings)
    return [] unless settings.key?("unserviceable_pincodes")

    pins = settings["unserviceable_pincodes"]
    return ["unserviceable_pincodes must be a list of PIN codes"] unless pins.is_a?(Array)
    return ["unserviceable_pincodes can have at most #{MAX_UNSERVICEABLE_PINCODES} entries"] if pins.size > MAX_UNSERVICEABLE_PINCODES

    invalid = pins.reject { |pin| pin.is_a?(String) && pin.strip.match?(PIN_FORMAT) }
    return [] if invalid.empty?

    ["unserviceable_pincodes has invalid entries (use 3 to 6 digits, not starting with 0): #{invalid.first(5).map(&:to_s).join(', ')}"]
  end

  def notification_email_problems(settings)
    return [] unless settings.key?("order_notification_emails")

    emails = settings["order_notification_emails"]
    return ["order_notification_emails must be a list of email addresses"] unless emails.is_a?(Array)
    return ["order_notification_emails can have at most #{MAX_ORDER_NOTIFICATION_EMAILS} addresses"] if emails.size > MAX_ORDER_NOTIFICATION_EMAILS

    invalid = emails.reject { |email| email.is_a?(String) && email.strip.match?(URI::MailTo::EMAIL_REGEXP) }
    return [] if invalid.empty?

    ["order_notification_emails has invalid addresses: #{invalid.map(&:to_s).join(', ')}"]
  end
end
