# app/controllers/api/v1/coupons_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class CouponsController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:validate]

      # POST /api/v1/coupons/validate
      # Validates a coupon code against candidate items and user.
      # Pure query: Does NOT persist a redemption or modify database state.
      def validate
        code = params[:code].to_s.strip
        if code.blank?
          return render_error("common.validation_error", "Coupon code is required", :bad_request)
        end

        items = params[:items]
        if items.blank?
          return render_error("common.validation_error", "Items required to validate coupon", :bad_request)
        end

        first_item = Array(items).first
        organization = Current.store || current_user&.organization
        unless organization
          product = Product.find_by(id: first_item&.[](:product_id) || first_item&.[]("product_id"))
          organization = product&.organization
        end

        unless organization
          return render_error("common.not_found", "Store organization not found", :not_found)
        end

        items_breakdown = []
        begin
          Array(items).each do |item|
            variant_id = item[:product_variant_id] || item["product_variant_id"]
            variant = ProductVariant.joins(:product).where(products: { org_id: organization.id }).find_by(id: variant_id)
            raise PricingService::PricingError, "Variant not found for variant ID: #{variant_id}" unless variant

            qty = (item[:quantity] || item["quantity"]).to_i
            raise PricingService::PricingError, "Quantity must be greater than zero" if qty < 1

            line_total = (BigDecimal(variant.price.to_s) * qty).round(2, BigDecimal::ROUND_HALF_UP)
            items_breakdown << {
              product_id: variant.product_id,
              product_variant_id: variant.id,
              price: variant.price.to_f,
              quantity: qty,
              total: line_total.to_f
            }
          end
        rescue PricingService::PricingError => e
          return render_error("common.operation_failed", e.message, :unprocessable_entity)
        end

        coupon = Coupon.where(org_id: organization.id).find_by(code: code.upcase)
        unless coupon
          return render_error("coupons.not_found", "Coupon not found", :not_found)
        end

        result = CouponValidator.validate(
          coupon: coupon,
          items_breakdown: items_breakdown,
          user: current_user,
          organization: organization
        )

        if result.valid?
          render_success(
            {
              valid: true,
              coupon_id: coupon.id,
              code: coupon.code,
              description: coupon.description,
              discount_type: coupon.discount_type,
              discount_value: coupon.discount_value.to_f,
              discount_amount: result.discount_amount.to_f,
              eligible_subtotal: result.eligible_subtotal.to_f,
              max_discount: coupon.max_discount&.to_f,
              min_subtotal: coupon.min_subtotal.to_f
            },
            "coupons.valid"
          )
        else
          render_error("coupons.invalid", result.error_message, :unprocessable_entity)
        end
      end
    end
  end
end
