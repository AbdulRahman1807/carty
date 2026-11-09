# app/services/coupon_validator.rb
# frozen_string_literal: true

class CouponValidator
  Result = Struct.new(
    :valid,
    :coupon,
    :discount_amount,
    :eligible_subtotal,
    :eligible_item_indexes,
    :error_code,
    :error_message,
    keyword_init: true
  ) do
    def valid?
      valid == true
    end
  end

  class << self
    def validate(coupon:, items_breakdown:, user: nil, organization: nil, now: Time.current)
      return invalid_result(:missing_coupon, "Coupon is required") unless coupon

      coupon = find_coupon(coupon, organization) if coupon.is_a?(String)
      return invalid_result(:not_found, "Coupon not found") unless coupon

      # 0. Store scope check
      if organization.present? && coupon.org_id != organization.id
        return invalid_result(:not_found, "Coupon not found", coupon)
      end

      if user.present? && !user.guest? && user.respond_to?(:org_id) && user.org_id.present? && user.org_id != coupon.org_id
        return invalid_result(:not_found, "Coupon not found", coupon)
      end

      # 1. Active status check
      unless coupon.is_active
        return invalid_result(:inactive, "Coupon is inactive", coupon)
      end

      # 2. Start and expiration timestamps
      if coupon.starts_at.present? && now < coupon.starts_at
        return invalid_result(:not_yet_active, "Coupon is not active yet", coupon)
      end

      if coupon.expires_at.present? && now > coupon.expires_at
        return invalid_result(:expired, "Coupon has expired", coupon)
      end

      # 3. Global redemption limit
      if coupon.global_limit_reached?
        return invalid_result(:global_limit_reached, "Coupon redemption limit has been reached", coupon)
      end

      # 4. Per-user redemption limit
      if coupon.max_redemptions_per_user.present?
        if user.nil? || (user.respond_to?(:guest?) && user.guest?)
          return invalid_result(:login_required, "Sign in required to use this coupon", coupon)
        end

        if coupon.user_limit_reached?(user)
          return invalid_result(:user_limit_reached, "You have already used this coupon the maximum allowed number of times", coupon)
        end
      end

      # 5. Eligible Products / Categories & Subtotal
      items = items_breakdown || []
      product_ids = items.map { |i| i[:product_id] || i["product_id"] }.compact.uniq
      products_by_id = Product.where(id: product_ids).index_by(&:id)

      variant_ids = items.map { |i| i[:product_variant_id] || i["product_variant_id"] }.compact.uniq
      variants_by_id = variant_ids.any? ? ProductVariant.where(id: variant_ids).includes(:product).index_by(&:id) : {}

      eligible_subtotal_bd = BigDecimal("0.00")
      has_category_restriction = coupon.category_id.present?

      allowed_category_ids = if has_category_restriction
        [coupon.category_id] + Category.where(parent_id: coupon.category_id).pluck(:id)
      else
        []
      end

      eligible_item_indexes = []
      items.each_with_index do |item, index|
        v_id = item[:product_variant_id] || item["product_variant_id"]
        prod_id = item[:product_id] || item["product_id"]
        product = variants_by_id[v_id]&.product || products_by_id[prod_id]
        item_total = BigDecimal((item[:total] || item["total"] || 0).to_s)

        if has_category_restriction
          if product && allowed_category_ids.include?(product.category_id)
            eligible_subtotal_bd += item_total
            eligible_item_indexes << index
          end
        else
          eligible_subtotal_bd += item_total
          eligible_item_indexes << index
        end
      end

      if has_category_restriction && eligible_subtotal_bd <= BigDecimal("0.00")
        return invalid_result(:not_applicable, "Coupon is not applicable to any items in your order", coupon)
      end

      # 6. Minimum eligible order subtotal
      min_subtotal_bd = BigDecimal((coupon.min_subtotal || 0).to_s)
      if eligible_subtotal_bd < min_subtotal_bd
        formatted_min = format("%.2f", min_subtotal_bd)
        return invalid_result(:minimum_not_met, "Order subtotal must be at least ₹#{formatted_min} to use this coupon", coupon)
      end

      # 7. Discount calculation
      discount_bd = calculate_discount(coupon, eligible_subtotal_bd)

      Result.new(
        valid: true,
        coupon: coupon,
        discount_amount: discount_bd,
        eligible_subtotal: eligible_subtotal_bd,
        eligible_item_indexes: eligible_item_indexes,
        error_code: nil,
        error_message: nil
      )
    end

    private

    def find_coupon(code, organization)
      return nil unless organization.present?

      normalized_code = code.to_s.strip.upcase
      Coupon.where(org_id: organization.id).find_by(code: normalized_code)
    end

    def calculate_discount(coupon, eligible_subtotal)
      raw_discount = if coupon.percentage?
        (eligible_subtotal * BigDecimal(coupon.discount_value.to_s) / BigDecimal("100")).round(2, BigDecimal::ROUND_HALF_UP)
      else
        BigDecimal(coupon.discount_value.to_s)
      end

      # Max discount cap for percentage or fixed coupons if configured
      if coupon.max_discount.present? && coupon.max_discount > 0
        max_discount_bd = BigDecimal(coupon.max_discount.to_s)
        raw_discount = [raw_discount, max_discount_bd].min
      end

      # Discount cannot exceed eligible subtotal and cannot be negative
      [[raw_discount, BigDecimal("0.00")].max, eligible_subtotal].min
    end

    def invalid_result(code, message, coupon = nil)
      Result.new(
        valid: false,
        coupon: coupon,
        discount_amount: BigDecimal("0.00"),
        eligible_subtotal: BigDecimal("0.00"),
        eligible_item_indexes: [],
        error_code: code,
        error_message: message
      )
    end
  end
end
