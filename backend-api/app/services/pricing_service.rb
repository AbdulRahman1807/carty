# app/services/pricing_service.rb
# frozen_string_literal: true

# Every amount is BigDecimal rupees, rounded half-up to the paisa, from the price lookup to the
# returned totals; Float never enters the arithmetic. The pricing_details snapshot is stored in
# its JSON form, where amounts are decimal strings (see .snapshot).
class PricingService
  class PricingError < StandardError; end

  # The least a new order can total: Razorpay takes payments of ₹1 and more, and cash on delivery
  # needs something to collect. A coupon or discount that takes a cart lower is refused.
  MINIMUM_TOTAL = BigDecimal("1")

  # Why a new order priced at `pricing` can't be placed, or nil when it can.
  def self.below_minimum_message(pricing)
    return nil if pricing[:serviceable] == false # refused for the address, with its own message
    return nil unless pricing[:subtotal].to_d.positive? && pricing[:total].to_d < MINIMUM_TOTAL

    "The order total must be at least #{Inr.format(MINIMUM_TOTAL)}." +
      (pricing[:coupon_code].present? ? " Coupon #{pricing[:coupon_code]} takes it lower, so it can't be used on this cart." : "")
  end

  class << self
    # Central authoritative price calculation for an array of items and optional address/coupon/discount.
    # use_variant_prices: true enforces authoritative DB lookup on ProductVariant (used during cart, quote, checkout).
    # use_variant_prices: false preserves item snapshot prices (used when recalculating existing historical orders).
    # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
    def calculate(items:, shipping_address: nil, coupon_code: nil, coupon: nil, user: nil, organization: nil, discount: nil, use_variant_prices: true, shipping_fee: nil, shipping_details: nil, tax_rate: nil, tax_inclusive: nil, tax_shipping: true)
      # 1. Lines at their authoritative prices
      items_breakdown = normalize_items(items).map { |item| price_line(item, use_variant_prices) }
      subtotal_bd = items_breakdown.sum(BigDecimal("0.00")) { |line| line[:total] }

      # 2. Coupon Validation & Discount handling
      applied_coupon, coupon_details, discount_bd, discount_eligible_indexes = apply_discount(
        items_breakdown: items_breakdown, subtotal: subtotal_bd, coupon_code: coupon_code, coupon: coupon,
        user: user, organization: organization, discount: discount, use_variant_prices: use_variant_prices
      )

      # 3. Tax is charged on the discounted amount: GstCalculator takes the discount (step 5).

      store = organization || (defined?(Current) ? Current.store : nil)

      # 4. Shipping Calculation
      shipping_result = shipping_for(subtotal: subtotal_bd, shipping_address: shipping_address, store: store,
                                     shipping_fee: shipping_fee, shipping_details: shipping_details)

      # 5. GST (inclusive by default: extracted from prices, not added on top)
      tax_result = GstCalculator.calculate(
        lines: items_breakdown.each_with_index.map { |it, i|
          {
            key: it[:product_variant_id] || it[:product_id],
            gross: it[:total],
            rate: it[:gst_rate],
            hsn_code: it[:hsn_code],
            discount_eligible: discount_eligible_indexes.nil? || discount_eligible_indexes.include?(i),
          }
        },
        discount: discount_bd,
        shipping_fee: shipping_result.serviceable ? shipping_result.shipping_fee : BigDecimal("0"),
        address: parse_address(shipping_address),
        organization: store,
        default_rate: tax_rate,
        inclusive: tax_inclusive,
        tax_shipping: tax_shipping
      )

      # 6. Final Authoritative Total
      total_bd = if !shipping_result.serviceable
        BigDecimal("0.00")
      elsif tax_result.inclusive
        (subtotal_bd - discount_bd + shipping_result.shipping_fee).round(2, BigDecimal::ROUND_HALF_UP)
      else
        (subtotal_bd - discount_bd + shipping_result.shipping_fee + tax_result.tax_amount).round(2, BigDecimal::ROUND_HALF_UP)
      end

      pricing_result(items_breakdown: items_breakdown, subtotal: subtotal_bd, discount: discount_bd, coupon_details: coupon_details,
                     applied_coupon: applied_coupon, shipping_result: shipping_result, tax_result: tax_result, total: total_bd)
    end
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

    # Calculates authoritative pricing for an existing Order record.
    # Uses persisted order_item prices and order.discount to protect historical orders.
    # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
    def calculate_order(order)
      items = if order.order_items.loaded?
        in_memory = order.order_items.reject(&:marked_for_destruction?)
        # Unsaved items only exist in memory; otherwise the saved order's items are read afresh.
        if order.persisted? && in_memory.none?(&:new_record?)
          order.order_items.reload.to_a
        else
          in_memory
        end
      else
        order.order_items.to_a
      end

      items_payload = items.map do |item|
        {
          product_id: item.product_id,
          product_variant_id: item.product_variant_id,
          product_name: item.product_name,
          variant_name: item.variant_name,
          product_description: (item.respond_to?(:product_description) ? item.product_description : nil),
          price: item.price,
          quantity: item.quantity,
          gst_rate: item.gst_rate,
          hsn_code: item.hsn_code,
        }
      end

      pd = if order.persisted? && order.pricing_details.present?
        if order.pricing_details.is_a?(String)
          (JSON.parse(order.pricing_details) rescue {}) || {}
        elsif order.pricing_details.is_a?(Hash)
          order.pricing_details
        else
          {}
        end
      else
        {}
      end

      historical_shipping = order.shipping_fee if pd.present? && order.shipping_fee.present?
      historical_shipping_details = pd["shipping_details"] || pd[:shipping_details] if pd.present?
      historical_tax_rate = pd.dig("tax_details", "rate") || pd.dig(:tax_details, :rate) if pd.present?
      # Orders priced before GST-inclusive support carry no "inclusive" flag and were tax-exclusive.
      historical_inclusive = if pd.present?
        flag = pd.dig("tax_details", "inclusive")
        flag = pd.dig(:tax_details, :inclusive) if flag.nil?
        flag.nil? ? false : flag
      end
      # Legacy (pre-GST-engine) snapshots taxed goods only, never shipping.
      legacy_snapshot = pd.present? && pd.dig("tax_details", "regime").nil? && pd.dig(:tax_details, :regime).nil?

      calculate(
        items: items_payload,
        shipping_address: order.shipping_address,
        coupon: order.coupon,
        coupon_code: order.coupon_code,
        discount: order.respond_to?(:discount) ? order.discount : 0,
        user: order.user,
        organization: order.organization,
        use_variant_prices: false,
        shipping_fee: historical_shipping,
        shipping_details: historical_shipping_details,
        tax_rate: historical_tax_rate,
        tax_inclusive: historical_inclusive,
        tax_shipping: !legacy_snapshot
      )
    end
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

    # Public alias for cart or checkout pricing quotes
    def quote(items:, shipping_address: nil, coupon_code: nil, user: nil, organization: nil, discount: nil)
      pricing = calculate(
        items: items,
        shipping_address: shipping_address,
        coupon_code: coupon_code,
        user: user,
        organization: organization,
        discount: discount,
        use_variant_prices: true
      )
      message = below_minimum_message(pricing)
      raise PricingError, message if message

      pricing
    end

    private

    # One line of the breakdown: the variant's current price (use_variant_prices) or the price
    # saved on the item, times the quantity, with what tax and the order snapshot need.
    # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
    def price_line(item, use_variant_prices)
      variant_id = item[:product_variant_id] || item["product_variant_id"]
      variant = ProductVariant.find_by(id: variant_id) if variant_id.present?

      qty = (item[:quantity] || item["quantity"]).to_i
      raise PricingError, "Quantity must be greater than zero" if qty < 1

      price_bd = if use_variant_prices
        raise PricingError, "Variant not found for variant ID: #{variant_id}" unless variant
        BigDecimal(variant.price.to_s)
      else
        item_price = item[:price] || item["price"]
        if item_price.present?
          BigDecimal(item_price.to_s)
        elsif variant
          BigDecimal(variant.price.to_s)
        else
          BigDecimal("0.00")
        end
      end

      line_total_bd = (price_bd * qty).round(2, BigDecimal::ROUND_HALF_UP)

      product_for_tax = variant&.product
      item_gst_rate = item.key?(:gst_rate) || item.key?("gst_rate") ? (item[:gst_rate] || item["gst_rate"]) : product_for_tax&.gst_rate
      item_hsn = item[:hsn_code] || item["hsn_code"] || product_for_tax&.hsn_code

      {
        product_id: item[:product_id] || item["product_id"] || variant&.product_id,
        gst_rate: item_gst_rate.nil? ? nil : BigDecimal(item_gst_rate.to_s),
        hsn_code: item_hsn,
        product_variant_id: variant&.id,
        product_name: item[:product_name] || item["product_name"] || variant&.product&.name || "Product",
        variant_name: item[:variant_name] || item["variant_name"] || variant&.name,
        product_description: item[:product_description] || item["product_description"] || variant&.product&.description,
        price: price_bd,
        quantity: qty,
        total: line_total_bd,
      }
    end
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

    # Returns [applied_coupon, coupon_details, discount, discount_eligible_indexes]. A coupon is
    # validated when prices are current (cart, quote, checkout); a recalculated order keeps the
    # discount it was given (discount:), capped at the subtotal.
    # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
    def apply_discount(items_breakdown:, subtotal:, coupon_code:, coupon:, user:, organization:, discount:, use_variant_prices:)
      if use_variant_prices && (coupon_code.present? || coupon.present?)
        validation = CouponValidator.validate(
          coupon: coupon || coupon_code,
          items_breakdown: items_breakdown,
          user: user,
          organization: organization
        )

        unless validation.valid?
          raise PricingError, validation.error_message
        end

        applied_coupon = validation.coupon
        coupon_details = {
          coupon_id: applied_coupon.id,
          code: applied_coupon.code,
          discount_type: applied_coupon.discount_type,
          discount_value: applied_coupon.discount_value,
          discount_amount: validation.discount_amount,
          eligible_subtotal: validation.eligible_subtotal,
          max_discount: applied_coupon.max_discount,
          min_subtotal: applied_coupon.min_subtotal,
        }
        [applied_coupon, coupon_details, validation.discount_amount, validation.eligible_item_indexes]
      elsif discount.present?
        # Direct discount passed (used when recalculating historical orders or explicit service calls)
        discount_bd = [BigDecimal(discount.to_s), BigDecimal("0.00")].max
        discount_bd = [discount_bd, subtotal].min # Cannot discount more than subtotal
        applied_coupon = nil
        coupon_details = nil
        if coupon.present? || coupon_code.present?
          coupon_target = coupon || (organization ? Coupon.find_by(org_id: organization.id, code: coupon_code.to_s.strip.upcase) : nil)
          if coupon_target
            coupon_details = {
              coupon_id: coupon_target.id,
              code: coupon_target.code,
              discount_type: coupon_target.discount_type,
              discount_value: coupon_target.discount_value,
              discount_amount: discount_bd,
            }
            applied_coupon = coupon_target
          end
        end
        [applied_coupon, coupon_details, discount_bd, nil]
      else
        [nil, nil, BigDecimal("0.00"), nil]
      end
    end
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

    # Shipping thresholds (e.g. Free Shipping threshold) are evaluated against the gross
    # merchandise subtotal before coupons, representing the qualifying cart value. A fee already
    # charged (shipping_fee:) is kept as it was.
    def shipping_for(subtotal:, shipping_address:, store:, shipping_fee:, shipping_details:)
      if shipping_fee.present?
        ship_details = (shipping_details.is_a?(Hash) ? shipping_details : {}).stringify_keys
        persisted_fee = BigDecimal(shipping_fee.to_s)
        ShippingCalculator::CalculationResult.new(
          shipping_fee: persisted_fee,
          free_shipping: ship_details["free_shipping"] || persisted_fee.zero?,
          rule_applied: ship_details["rule_applied"] || "standard_flat_rate",
          serviceable: true,
          error_message: nil,
          details: ship_details.presence || { persisted: true, shipping_fee: persisted_fee }
        )
      else
        ShippingCalculator.calculate(
          subtotal: subtotal,
          address: shipping_address,
          organization: store
        )
      end
    end

    # The totals calculate returns, with the snapshot stored in order.pricing_details (step 7).
    # rubocop:todo Metrics/MethodLength
    def pricing_result(items_breakdown:, subtotal:, discount:, coupon_details:, applied_coupon:, shipping_result:, tax_result:, total:)
      pricing_details = snapshot(
        currency: "INR",
        subtotal: subtotal,
        discount: discount,
        coupon: coupon_details,
        shipping_fee: shipping_result.shipping_fee,
        tax: tax_result.tax_amount,
        tax_inclusive: tax_result.inclusive,
        total: total,
        tax_details: tax_result.details,
        shipping_details: (shipping_result.details || {}).merge(
          rule_applied: shipping_result.rule_applied,
          free_shipping: shipping_result.free_shipping,
          serviceable: shipping_result.serviceable,
          logistics_tier: shipping_result.logistics_tier,
          estimated_delivery_days: shipping_result.estimated_delivery_days,
          estimated_delivery_label: shipping_result.estimated_delivery_label,
        ),
        items: items_breakdown,
      )

      {
        subtotal: subtotal,
        discount: discount,
        coupon: coupon_details,
        coupon_id: applied_coupon&.id,
        coupon_code: applied_coupon&.code,
        shipping_fee: shipping_result.shipping_fee,
        tax: tax_result.tax_amount,
        tax_inclusive: tax_result.inclusive,
        tax_details: tax_result.details,
        total: total,
        currency: "INR",
        serviceable: shipping_result.serviceable,
        error_message: shipping_result.error_message,
        logistics_tier: shipping_result.logistics_tier,
        estimated_delivery_days: shipping_result.estimated_delivery_days,
        estimated_delivery_label: shipping_result.estimated_delivery_label,
        items: items_breakdown,
        pricing_details: pricing_details,
      }
    end
    # rubocop:enable Metrics/MethodLength

    # The order's pricing_details column is jsonb. Storing the snapshot in its JSON form (string
    # keys, BigDecimal amounts as decimal strings such as "1899.5") keeps the in-memory value
    # identical to what is read back, and keeps every amount exact. Snapshots written before
    # this stored amounts as JSON numbers; readers accept both (BigDecimal(value.to_s)).
    def snapshot(details)
      details.as_json
    end

    def parse_address(address)
      return {} if address.blank?
      return (JSON.parse(address) rescue {}) if address.is_a?(String)
      return address.to_unsafe_h if address.respond_to?(:to_unsafe_h)

      address.respond_to?(:to_h) ? address.to_h : {}
    end

    def normalize_items(items)
      return [] if items.blank?

      if items.respond_to?(:to_a)
        items.to_a
      elsif items.is_a?(Array)
        items
      else
        [items]
      end
    end
  end
end
