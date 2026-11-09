# frozen_string_literal: true

# Order-level Indian GST engine.
#
# - Prices are GST-INCLUSIVE by default (Indian B2C display rule): tax is extracted from
#   the price, not added on top. Stores can switch to exclusive pricing with
#   business_settings["prices_include_tax"] = false (e.g. B2B catalogs).
# - Each line uses its product's GST rate (products.gst_rate), falling back to the store
#   default rate (business_settings["tax_rate"]).
# - Coupon discounts reduce the taxable value of the lines they apply to, allocated
#   proportionally to line value.
# - Shipping tax method is a store setting (business_settings["shipping_tax_method"]), because
#   the treatment of delivery charges on mixed-rate carts is a tax-advisor decision:
#     "highest_rate" (default, conservative): shipping taxed at the highest line rate.
#     "proportional": shipping apportioned across lines by value, each at its line's rate.
# - Place of supply for delivered goods is where delivery terminates (IGST Act s.10(1)(a)):
#   the shipping address state. Same state as seller → CGST + SGST (half each); different
#   state → IGST; outside India → "export" (IGST, or zero-rated under LUT — see details).
#   The seller's state comes from business_settings["gst_state"] or the GSTIN's first two digits
#   (the demo GSTIN is ignored outside development/test). There is no fallback state: a
#   GST-registered store with neither cannot take orders (see registration_status). If either
#   state cannot be recognised here, supply_type is "unknown" and tax is NOT split (never guessed). B2B bill-to/ship-to (s.10(1)(b)) is not supported: no buyer GSTIN capture.
# - Rates are restricted to the official GST rate set (ALLOWED_RATES). Which rate applies to a
#   product depends on its HSN classification and must be set by the merchant / their CA.
# - Stores marked legal.gst_exempt (unregistered) charge no GST.
#
# Tax is computed and rounded per line (half-up to paise), then summed.
class GstCalculator
  MAX_RATE = BigDecimal("0.40")
  ZERO = BigDecimal("0")
  # Official rates after the Sept 2025 rationalisation: nil, 5%, 18%, 40%, plus special rates
  # (0.25% rough diamonds, 1.5% cut/polished diamonds, 3% gold/silver/jewellery).
  ALLOWED_RATES = %w[0 0.0025 0.015 0.03 0.05 0.18 0.40].map { |r| BigDecimal(r) }.freeze
  SHIPPING_TAX_METHODS = %w[highest_rate proportional].freeze
  DEMO_GSTINS = %w[27AAPFU0955K1ZV].freeze

  # GSTIN state codes (first two digits of a GSTIN).
  STATE_CODES = {
    "01" => "Jammu and Kashmir", "02" => "Himachal Pradesh", "03" => "Punjab", "04" => "Chandigarh",
    "05" => "Uttarakhand", "06" => "Haryana", "07" => "Delhi", "08" => "Rajasthan", "09" => "Uttar Pradesh",
    "10" => "Bihar", "11" => "Sikkim", "12" => "Arunachal Pradesh", "13" => "Nagaland", "14" => "Manipur",
    "15" => "Mizoram", "16" => "Tripura", "17" => "Meghalaya", "18" => "Assam", "19" => "West Bengal",
    "20" => "Jharkhand", "21" => "Odisha", "22" => "Chhattisgarh", "23" => "Madhya Pradesh", "24" => "Gujarat",
    "26" => "Dadra and Nagar Haveli and Daman and Diu", "27" => "Maharashtra", "29" => "Karnataka", "30" => "Goa",
    "31" => "Lakshadweep", "32" => "Kerala", "33" => "Tamil Nadu", "34" => "Puducherry",
    "35" => "Andaman and Nicobar Islands", "36" => "Telangana", "37" => "Andhra Pradesh", "38" => "Ladakh"
  }.freeze

  Line = Struct.new(:key, :gross, :rate, :hsn_code, :discount_eligible, keyword_init: true)

  Result = Struct.new(:tax_amount, :inclusive, :details, keyword_init: true)

  class << self
    # lines: [{ key:, gross: (line total, BigDecimal), rate: (BigDecimal|nil), hsn_code:, discount_eligible: }]
    # tax_shipping: false only for recalculating legacy orders priced before shipping was taxed.
    def calculate(lines:, discount: ZERO, shipping_fee: ZERO, address: nil, organization: nil, default_rate: nil, inclusive: nil, tax_shipping: true)
      new(lines, discount, shipping_fee, address, organization, default_rate, inclusive, tax_shipping).calculate
    end

    def allowed_rate?(rate)
      return false if rate.nil? || rate.to_s.strip.empty?

      ALLOWED_RATES.include?(BigDecimal(rate.to_s))
    rescue ArgumentError
      false
    end

    def shipping_tax_method(organization)
      method = business_settings(organization)["shipping_tax_method"].to_s
      SHIPPING_TAX_METHODS.include?(method) ? method : "highest_rate"
    end

    def gstin(organization)
      legal = organization&.storefront_config.is_a?(Hash) ? organization.storefront_config["legal"] : nil
      legal.is_a?(Hash) ? legal["gstin"].to_s.strip.upcase : ""
    end

    # The example GSTIN shown in the admin UI and docs is never a real registration: outside
    # development/test it is ignored, so a store carrying it counts as unconfigured.
    def demo_gstin?(value)
      DEMO_GSTINS.include?(value.to_s.strip.upcase)
    end

    def demo_gstin_allowed?
      Rails.env.local?
    end

    def gstin_state(organization)
      value = gstin(organization)
      return nil if value.length < 2
      return nil if demo_gstin?(value) && !demo_gstin_allowed?

      STATE_CODES[value[0, 2]]
    end

    # :exempt     - store is not GST-registered (legal.gst_exempt); no GST charged
    # :configured - seller state known (business_settings["gst_state"] or a real GSTIN)
    # :missing    - GST-registered store with no usable registration state. Orders are refused,
    #               because a tax invoice cannot be split into CGST/SGST/IGST without it and
    #               the state is never guessed.
    def registration_status(organization)
      return :exempt if gst_exempt?(organization)

      seller_state(organization) ? :configured : :missing
    end

    def prices_include_tax?(organization)
      value = business_settings(organization)["prices_include_tax"]
      value.nil? ? true : ActiveModel::Type::Boolean.new.cast(value)
    end

    def store_default_rate(organization)
      raw = business_settings(organization)["tax_rate"]
      raw.present? ? BigDecimal(raw.to_s) : TaxCalculator.default_rate
    end

    def gst_exempt?(organization)
      legal = organization&.storefront_config.is_a?(Hash) ? organization.storefront_config["legal"] : nil
      legal.is_a?(Hash) && ActiveModel::Type::Boolean.new.cast(legal["gst_exempt"]) == true
    end

    def seller_state(organization)
      configured = business_settings(organization)["gst_state"].presence
      return normalize_state(configured) if configured

      gstin_state(organization)
    end

    # Accepts a state name, ISO subdivision code (e.g. "KA") or GST code (e.g. "29").
    # Returns the canonical state name, or nil if the value is not a recognised Indian state/UT.
    def normalize_state(value)
      v = value.to_s.strip
      return nil if v.empty?
      return STATE_CODES[v] if STATE_CODES.key?(v)

      subdivisions = Array(AddressMetadata.for_country("IN")[:subdivisions])
      by_code = subdivisions.find { |s| s[:code].to_s.casecmp?(v) || s["code"].to_s.casecmp?(v) }
      name = by_code && (by_code[:name] || by_code["name"])
      name ||= STATE_CODES.values.find { |n| n.casecmp?(v) }
      return nil unless name

      STATE_CODES.values.find { |n| n.casecmp?(name) } || name
    end

    def business_settings(organization)
      organization&.business_settings.is_a?(Hash) ? organization.business_settings : {}
    end
  end

  def initialize(lines, discount, shipping_fee, address, organization, default_rate, inclusive, tax_shipping)
    @organization = organization
    @tax_shipping = tax_shipping
    @default_rate = default_rate.present? ? BigDecimal(default_rate.to_s) : self.class.store_default_rate(organization)
    @inclusive = inclusive.nil? ? self.class.prices_include_tax?(organization) : inclusive
    @exempt = self.class.gst_exempt?(organization)
    @discount = [BigDecimal(discount.to_s), ZERO].max
    @shipping_fee = [BigDecimal(shipping_fee.to_s), ZERO].max
    @address = address.is_a?(Hash) ? address.stringify_keys : {}
    @lines = lines.map do |l|
      l = l.to_h.symbolize_keys
      Line.new(
        key: l[:key],
        gross: BigDecimal(l[:gross].to_s),
        rate: l[:rate].nil? ? @default_rate : BigDecimal(l[:rate].to_s),
        hsn_code: l[:hsn_code].presence,
        discount_eligible: l.fetch(:discount_eligible, true)
      )
    end
  end

  def calculate
    allocations = allocate_discount
    line_details = @lines.each_with_index.map do |line, i|
      net = [line.gross - allocations[i], ZERO].max
      taxable, tax = split(net, line.rate)
      {
        key: line.key, hsn_code: line.hsn_code, rate: line.rate.to_f,
        gross: line.gross.to_f, discount: allocations[i].to_f,
        taxable_value: taxable.to_f, tax: tax.to_f
      }.tap { |h| h[:_tax] = tax; h[:_taxable] = taxable }
    end

    shipping_method = self.class.shipping_tax_method(@organization)
    shipping_rate = @lines.map(&:rate).max || @default_rate
    ship_taxable, ship_tax, ship_parts = shipping_tax(line_details, shipping_method, shipping_rate)

    total_tax = line_details.sum(ZERO) { |d| d[:_tax] } + ship_tax
    total_taxable = line_details.sum(ZERO) { |d| d[:_taxable] } + ship_taxable
    line_details.each { |d| d.delete(:_tax); d.delete(:_taxable) }

    seller = self.class.seller_state(@organization)
    destination_country = @address["country"].to_s.strip.upcase.presence || "IN"
    buyer = destination_country == "IN" ? self.class.normalize_state(@address["state"]) : nil
    supply_type = if destination_country != "IN" then "export"
                  elsif seller.nil? || buyer.nil? then "unknown"
                  elsif seller.casecmp?(buyer) then "intra_state"
                  else "inter_state"
                  end

    components = if supply_type == "intra_state"
                   cgst = (total_tax / 2).round(2, BigDecimal::ROUND_HALF_UP)
                   { cgst: cgst.to_f, sgst: (total_tax - cgst).to_f, igst: 0.0 }
                 elsif supply_type.in?(%w[inter_state export])
                   { cgst: 0.0, sgst: 0.0, igst: total_tax.to_f }
                 else
                   { cgst: 0.0, sgst: 0.0, igst: 0.0, unsplit: total_tax.to_f }
                 end

    Result.new(
      tax_amount: total_tax,
      inclusive: @inclusive,
      details: {
        regime: "GST",
        inclusive: @inclusive,
        exempt: @exempt,
        rate: @default_rate.to_f,
        taxable_amount: total_taxable.to_f,
        tax_amount: total_tax.to_f,
        supply_type: supply_type,
        seller_state: seller,
        place_of_supply: buyer || (destination_country == "IN" ? nil : destination_country),
        components: components,
        lines: line_details,
        shipping: {
          amount: @shipping_fee.to_f, method: shipping_method,
          rate: (shipping_method == "highest_rate" ? shipping_rate.to_f : nil),
          taxable_value: ship_taxable.to_f, tax: ship_tax.to_f, parts: ship_parts
        },
        warnings: warnings(seller, buyer, destination_country),
        pin_state_check: pin_check(buyer, destination_country)&.then { |c| c.mismatch? ? { pin: c.pin, listed_states: c.expected_states } : nil },
        rounding: "ROUND_HALF_UP per line",
        currency: "INR"
      }
    )
  end

  private

  def warnings(seller, buyer, destination_country)
    return [] if @exempt

    list = []
    list << "seller_state_unknown" if seller.nil?
    list << "place_of_supply_unknown" if destination_country == "IN" && buyer.nil?
    list << "export_check_lut_zero_rating" if destination_country != "IN"
    list << "place_of_supply_pin_mismatch" if pin_check(buyer, destination_country)&.mismatch?
    list
  end

  # Advisory only: the selected state stays the place of supply even when India Post lists the
  # PIN elsewhere. The mismatch is recorded so the order can be reviewed, never auto-corrected.
  def pin_check(buyer, destination_country)
    return nil unless destination_country == "IN" && buyer

    @pin_check ||= PinStateLookup.check(pin: @address["zip_code"].presence || @address["postal_code"], state: buyer)
  end

  # Returns [taxable, tax, parts] for the shipping charge.
  def shipping_tax(line_details, method, highest_rate)
    return [@shipping_fee, ZERO, []] unless @tax_shipping
    return [ZERO, ZERO, []] if @shipping_fee <= 0

    if method == "proportional" && @lines.any?
      weights = line_details.map { |d| BigDecimal(d[:_taxable].to_s) + BigDecimal(d[:_tax].to_s) }
      base = weights.sum(ZERO)
      if base.positive?
        remaining = @shipping_fee
        parts = @lines.each_with_index.map do |line, i|
          share = i == @lines.size - 1 ? remaining : (@shipping_fee * weights[i] / base).round(2, BigDecimal::ROUND_HALF_UP)
          share = [share, remaining].min
          remaining -= share
          taxable, tax = split(share, line.rate)
          { key: line.key, rate: line.rate.to_f, amount: share.to_f, taxable_value: taxable.to_f, tax: tax.to_f, _t: taxable, _x: tax }
        end
        taxable = parts.sum(ZERO) { |p| p[:_t] }
        tax = parts.sum(ZERO) { |p| p[:_x] }
        parts.each { |p| p.delete(:_t); p.delete(:_x) }
        return [taxable, tax, parts]
      end
    end

    taxable, tax = split(@shipping_fee, highest_rate)
    [taxable, tax, []]
  end

  # Returns [taxable_value, tax] for an amount at `rate`.
  def split(amount, rate)
    return [amount, ZERO] if @exempt || rate.nil? || rate <= 0

    if @inclusive
      taxable = (amount / (1 + rate)).round(2, BigDecimal::ROUND_HALF_UP)
      [taxable, amount - taxable]
    else
      [amount, (amount * rate).round(2, BigDecimal::ROUND_HALF_UP)]
    end
  end

  # Spreads the discount over eligible lines in proportion to their value; the last
  # eligible line absorbs rounding so allocations sum exactly to the discount.
  def allocate_discount
    allocations = Array.new(@lines.size, ZERO)
    return allocations if @discount <= 0

    eligible = @lines.each_index.select { |i| @lines[i].discount_eligible }
    eligible = @lines.each_index.to_a if eligible.empty?
    base = eligible.sum(ZERO) { |i| @lines[i].gross }
    return allocations if base <= 0

    remaining = [@discount, base].min
    eligible.each_with_index do |i, idx|
      share = if idx == eligible.size - 1
                remaining
              else
                [(@discount * @lines[i].gross / base).round(2, BigDecimal::ROUND_HALF_UP), remaining].min
              end
      allocations[i] = share
      remaining -= share
    end
    allocations
  end
end
