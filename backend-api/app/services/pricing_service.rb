# app/services/pricing_service.rb
# frozen_string_literal: true

class PricingService
  class PricingError < StandardError; end

  class << self
    # Central authoritative price calculation for an array of items and optional address/coupon/discount.
    # use_variant_prices: true enforces authoritative DB lookup on ProductVariant (used during cart, quote, checkout).
    # use_variant_prices: false preserves item snapshot prices (used when recalculating existing historical orders).
    def calculate(items:, shipping_address: nil, coupon_code: nil, coupon: nil, user: nil, organization: nil, discount: nil, use_variant_prices: true, shipping_fee: nil, shipping_details: nil, tax_rate: nil, tax_inclusive: nil, tax_shipping: true)
      items_array = normalize_items(items)

      items_breakdown = []
      subtotal_bd = BigDecimal("0.00")

      items_array.each do |item|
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
        subtotal_bd += line_total_bd

        product_for_tax = variant&.product
        item_gst_rate = item.key?(:gst_rate) || item.key?("gst_rate") ? (item[:gst_rate] || item["gst_rate"]) : product_for_tax&.gst_rate
        item_hsn = item[:hsn_code] || item["hsn_code"] || product_for_tax&.hsn_code

        items_breakdown << {
          product_id: item[:product_id] || item["product_id"] || variant&.product_id,
          gst_rate: item_gst_rate&.to_f,
          hsn_code: item_hsn,
          product_variant_id: variant&.id,
          product_name: item[:product_name] || item["product_name"] || variant&.product&.name || "Product",
          variant_name: item[:variant_name] || item["variant_name"] || variant&.name,
          product_description: item[:product_description] || item["product_description"] || variant&.product&.description,
          price: price_bd.to_f,
          quantity: qty,
          total: line_total_bd.to_f
        }
      end

      # 2. Coupon Validation & Discount handling
      applied_coupon = nil
      coupon_details = nil
      discount_bd = BigDecimal("0.00")
      discount_eligible_indexes = nil

      if use_variant_prices && (coupon_code.present? || coupon.present?)
        coupon_target = coupon || coupon_code
        validation = CouponValidator.validate(
          coupon: coupon_target,
          items_breakdown: items_breakdown,
          user: user,
          organization: organization
        )

        unless validation.valid?
          raise PricingError, validation.error_message
        end

        applied_coupon = validation.coupon
        discount_bd = validation.discount_amount
        discount_eligible_indexes = validation.eligible_item_indexes
        coupon_details = {
          coupon_id: applied_coupon.id,
          code: applied_coupon.code,
          discount_type: applied_coupon.discount_type,
          discount_value: applied_coupon.discount_value.to_f,
          discount_amount: discount_bd.to_f,
          eligible_subtotal: validation.eligible_subtotal.to_f,
          max_discount: applied_coupon.max_discount&.to_f,
          min_subtotal: applied_coupon.min_subtotal.to_f
        }
      elsif discount.present?
        # Direct discount passed (used when recalculating historical orders or explicit service calls)
        discount_bd = [BigDecimal(discount.to_s), BigDecimal("0.00")].max
        discount_bd = [discount_bd, subtotal_bd].min # Cannot discount more than subtotal
        if coupon.present? || coupon_code.present?
          coupon_target = coupon || (organization ? Coupon.find_by(org_id: organization.id, code: coupon_code.to_s.strip.upcase) : nil)
          if coupon_target
            coupon_details = {
              coupon_id: coupon_target.id,
              code: coupon_target.code,
              discount_type: coupon_target.discount_type,
              discount_value: coupon_target.discount_value.to_f,
              discount_amount: discount_bd.to_f
            }
            applied_coupon = coupon_target
          end
        end
      end

      # 3. Taxable amount
      # Tax is calculated on the net taxable amount (subtotal - discount)
      # ensuring customers are only taxed on the actual discounted merchandise value.
      taxable_amount_bd = [subtotal_bd - discount_bd, BigDecimal("0.00")].max

      store = organization || (defined?(Current) ? Current.store : nil)

      # 4. Shipping Calculation
      # Note: Shipping thresholds (e.g. Free Shipping threshold) are evaluated
      # against the gross merchandise subtotal (subtotal_bd) before coupons,
      # representing the qualifying cart value.
      shipping_result = if shipping_fee.present?
        ship_details = (shipping_details.is_a?(Hash) ? shipping_details : {}).stringify_keys
        ShippingCalculator::CalculationResult.new(
          shipping_fee: BigDecimal(shipping_fee.to_s),
          free_shipping: ship_details["free_shipping"] || BigDecimal(shipping_fee.to_s).zero?,
          rule_applied: ship_details["rule_applied"] || "standard_flat_rate",
          serviceable: true,
          error_message: nil,
          details: ship_details.presence || { persisted: true, shipping_fee: BigDecimal(shipping_fee.to_s).to_f }
        )
      else
        ShippingCalculator.calculate(
          subtotal: subtotal_bd,
          address: shipping_address,
          organization: store
        )
      end

      # 5. GST (inclusive by default: extracted from prices, not added on top)
      tax_result = GstCalculator.calculate(
        lines: items_breakdown.each_with_index.map { |it, i|
          {
            key: it[:product_variant_id] || it[:product_id],
            gross: BigDecimal(it[:total].to_s),
            rate: it[:gst_rate],
            hsn_code: it[:hsn_code],
            discount_eligible: discount_eligible_indexes.nil? || discount_eligible_indexes.include?(i)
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

      # 7. Pricing Details Snapshot (stored in order.pricing_details)
      pricing_details = {
        currency: "INR",
        subtotal: subtotal_bd.to_f,
        discount: discount_bd.to_f,
        coupon: coupon_details,
        shipping_fee: shipping_result.shipping_fee.to_f,
        tax: tax_result.tax_amount.to_f,
        tax_inclusive: tax_result.inclusive,
        total: total_bd.to_f,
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
      }

      {
        subtotal: subtotal_bd.to_f,
        discount: discount_bd.to_f,
        coupon: coupon_details,
        coupon_id: applied_coupon&.id,
        coupon_code: applied_coupon&.code,
        shipping_fee: shipping_result.shipping_fee.to_f,
        tax: tax_result.tax_amount.to_f,
        tax_inclusive: tax_result.inclusive,
        tax_details: tax_result.details,
        total: total_bd.to_f,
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

    # Calculates authoritative pricing for an existing Order record.
    # Uses persisted order_item prices and order.discount to protect historical orders.
    def calculate_order(order)
      items = if order.order_items.loaded?
        in_memory = order.order_items.reject(&:marked_for_destruction?)
        if in_memory.any?(&:new_record?)
          in_memory
        elsif order.persisted?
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
          hsn_code: item.hsn_code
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

    # Public alias for cart or checkout pricing quotes
    def quote(items:, shipping_address: nil, coupon_code: nil, user: nil, organization: nil, discount: nil)
      calculate(
        items: items,
        shipping_address: shipping_address,
        coupon_code: coupon_code,
        user: user,
        organization: organization,
        discount: discount,
        use_variant_prices: true
      )
    end

    private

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
