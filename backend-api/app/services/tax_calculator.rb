# app/services/tax_calculator.rb
# frozen_string_literal: true

class TaxCalculator
  DEFAULT_TAX_RATE = BigDecimal("0.18") # 18% standard GST baseline
  DEFAULT_TAX_NAME = "GST (18%)"
  DEFAULT_ROUNDING_MODE = BigDecimal::ROUND_HALF_UP

  TaxResult = Struct.new(
    :tax_amount,
    :taxable_amount,
    :rate,
    :tax_name,
    :details,
    keyword_init: true
  )

  class << self
    def default_rate
      @default_rate || Rails.application.config.x.tax&.dig(:default_rate) || DEFAULT_TAX_RATE
    end

    def default_rate=(val)
      @default_rate = val ? BigDecimal(val.to_s) : nil
    end

    def tax_name
      @tax_name || Rails.application.config.x.tax&.dig(:tax_name) || DEFAULT_TAX_NAME
    end

    def tax_name=(val)
      @tax_name = val
    end

    def rounding_mode
      @rounding_mode || Rails.application.config.x.tax&.dig(:rounding_mode) || DEFAULT_ROUNDING_MODE
    end

    def rounding_mode=(val)
      @rounding_mode = val
    end

    def reset_configuration!
      @default_rate = nil
      @tax_name = nil
      @rounding_mode = nil
    end

    # Calculates tax deterministically and reproducibly.
    # Tax is computed on the net taxable amount (e.g. subtotal - discount).
    # Double application is prevented by applying tax strictly once at the order level.
    def calculate(taxable_amount:, rate: nil, address: nil, organization: nil)
      taxable_bd = [BigDecimal(taxable_amount.to_s), BigDecimal("0.00")].max
      store = organization || (defined?(Current) ? Current.store : nil)
      store_biz = store&.business_settings.is_a?(Hash) ? store.business_settings : {}
      store_rate = store_biz["tax_rate"]
      store_name = store_biz["tax_name"]

      effective_rate = if rate.present?
        BigDecimal(rate.to_s)
      elsif store_rate.present?
        BigDecimal(store_rate.to_s)
      else
        default_rate
      end

      tax_amount = (taxable_bd * effective_rate).round(2, rounding_mode)
      effective_name = store_name.presence || "#{tax_name_prefix(effective_rate)} (#{(effective_rate * 100).to_i}%)"

      TaxResult.new(
        tax_amount: tax_amount,
        taxable_amount: taxable_bd,
        rate: effective_rate,
        tax_name: effective_name,
        details: {
          rate: effective_rate.to_f,
          taxable_amount: taxable_bd.to_f,
          tax_amount: tax_amount.to_f,
          rounding: "ROUND_HALF_UP",
          currency: "INR"
        }
      )
    end

    private

    def tax_name_prefix(rate)
      rate == default_rate ? "GST" : "Tax"
    end
  end
end
