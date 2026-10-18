# app/controllers/api/v1/orders_controller.rb
module Api
  module V1
    class OrdersController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:create, :preview]
      load_and_authorize_resource
      skip_load_and_authorize_resource only: [:create, :preview]

      def index
        orders = Order.accessible_by(current_ability)
                      .includes(:user, order_items: :product)
                      .order(created_at: :desc)
                      .paginate(page: params[:page] || 1, per_page: params[:per_page] || 10)

        render_success(
          {
            data: OrderBlueprint.render_as_json(orders),
            meta: {
              current_page: orders.current_page,
              per_page: orders.per_page,
              total_pages: orders.total_pages,
              total_count: orders.total_entries
            }
          }
        )
      end

      def show
        render_success(OrderBlueprint.render_as_json(@order))
      end

      def preview
        items = params[:items]
        if items.blank?
          return render_error("common.validation_error", "Items required", :bad_request)
        end

        shipping_addr = nil
        addr_id = params[:address_id].presence || params.dig(:order, :address_id).presence
        if addr_id.present? && current_user
          saved_addr = current_user.addresses.find_by(id: addr_id)
          shipping_addr = saved_addr&.to_order_snapshot
        end

        shipping_addr ||= if params[:shipping_address].present?
          params[:shipping_address].respond_to?(:to_unsafe_h) ? params[:shipping_address].to_unsafe_h : params[:shipping_address]
        elsif params.dig(:order, :shipping_address).present?
          params[:order][:shipping_address].respond_to?(:to_unsafe_h) ? params[:order][:shipping_address].to_unsafe_h : params[:order][:shipping_address]
        else
          {}
        end

        coupon_code = params[:coupon_code].presence || params.dig(:order, :coupon_code).presence

        first_item = Array(items).first
        product = Product.find_by(id: first_item&.[](:product_id) || first_item&.[]("product_id"))
        org = product&.organization || current_user&.organization

        begin
          quote = PricingService.quote(
            items: items,
            shipping_address: shipping_addr,
            coupon_code: coupon_code,
            user: current_user,
            organization: org
          )
          render_success(quote)
        rescue PricingService::PricingError => e
          render_error("common.operation_failed", e.message, :unprocessable_entity)
        end
      end

      def create
        @order = Order.new(order_params)
        assign_order_owner!

        unless @order.user && @order.organization
          @order.errors.add(:base, "Unable to determine order owner")
          return handle_response(@order)
        end

        shipping_addr = nil
        addr_id = params[:address_id].presence || params.dig(:order, :address_id).presence
        if addr_id.present? && current_user
          saved_addr = current_user.addresses.find_by(id: addr_id)
          shipping_addr = saved_addr&.to_order_snapshot
        end
        shipping_addr ||= guest_shipping_address
        if shipping_addr.blank? || shipping_addr["address"].blank? || shipping_addr["zip_code"].blank?
          @order.errors.add(:base, "Delivery address with street address and zip code is required to place an order")
          return handle_response(@order)
        end

        # Serviceability check for physical delivery
        svc = ShippingCalculator.serviceability(shipping_addr)
        unless svc[:serviceable]
          @order.errors.add(:base, svc[:error_message] || "Delivery is not available to this address")
          return handle_response(@order)
        end

        @order.shipping_address = serialize_address(shipping_addr || {})

        ActiveRecord::Base.transaction do
          items = params[:items]

          if items.blank?
            @order.errors.add(:base, "Items required")
            raise ActiveRecord::Rollback
          end

          items_payload = []

          items.each do |item|
            product = Product.find_by(id: item[:product_id] || item["product_id"])
            unless product
              @order.errors.add(:base, "Product not found")
              raise ActiveRecord::Rollback
            end

            if product.org_id != @order.org_id
              @order.errors.add(:base, "All items must belong to the same store")
              raise ActiveRecord::Rollback
            end

            variant = product.variants.find_by(id: item[:product_variant_id] || item["product_variant_id"])
            unless variant
              @order.errors.add(:base, "Variant not found")
              raise ActiveRecord::Rollback
            end

            qty = (item[:quantity] || item["quantity"]).to_i

            if qty < 1
              @order.errors.add(:base, "Invalid quantity")
              raise ActiveRecord::Rollback
            end

            variant.lock!

            if qty > variant.stock
              @order.errors.add(:base, "Only #{variant.stock} items available")
              raise ActiveRecord::Rollback
            end

            variant.update!(stock: variant.stock - qty)

            line_total = (variant.price.to_d * qty).round(2, BigDecimal::ROUND_HALF_UP)

            @order.order_items.build(
              product_id: product.id,
              product_variant_id: variant.id,
              product_name: product.name,
              price: variant.price,
              quantity: qty,
              total: line_total
            )

            items_payload << {
              product_id: product.id,
              product_variant_id: variant.id,
              product_name: product.name,
              quantity: qty
            }
          end

          # Coupon Validation & Locking under transaction
          coupon_code = params[:coupon_code].presence || order_params[:coupon_code].presence
          coupon = nil
          if coupon_code.present?
            coupon = Coupon.where(org_id: @order.org_id).find_by(code: coupon_code.to_s.strip.upcase)
            unless coupon
              @order.errors.add(:base, "Coupon not found")
              raise ActiveRecord::Rollback
            end

            coupon.lock!
          end

          # Centralized Authoritative Server-side Pricing
          begin
            pricing = PricingService.calculate(
              items: items_payload,
              shipping_address: shipping_addr,
              coupon: coupon,
              user: @order.user,
              organization: @order.organization
            )
          rescue PricingService::PricingError => e
            @order.errors.add(:base, e.message)
            raise ActiveRecord::Rollback
          end

          unless pricing[:serviceable]
            @order.errors.add(:base, pricing[:error_message] || "Shipping serviceability check failed")
            raise ActiveRecord::Rollback
          end

          @order.coupon = coupon
          @order.coupon_code = coupon&.code
          @order.subtotal = pricing[:subtotal]
          @order.discount = pricing[:discount]
          @order.shipping_fee = pricing[:shipping_fee]
          @order.tax = pricing[:tax]
          @order.total = pricing[:total]
          @order.pricing_details = pricing[:pricing_details]

          unless @order.save
            raise ActiveRecord::Rollback
          end

          if coupon.present? && pricing[:discount] > 0
            @order.create_coupon_redemption!(
              coupon: coupon,
              user: @order.user,
              discount_amount: pricing[:discount],
              status: "reserved"
            )
          end
        end

        if @order.persisted?
          # Clear user's cart after successful order
          current_user&.cart&.cart_items&.destroy_all

          render_success(
            OrderBlueprint.render_as_json(@order),
            "common.created",
            nil,
            :created
          )
        else
          handle_response(@order)
        end
      end

      def update
  new_status = update_params[:status]

  if new_status.present? && !valid_status_transition?(@order.status, new_status)
    return render_error(
      "common.operation_failed",
      "Invalid order status transition",
      :unprocessable_entity
    )
  end

  if @order.update(update_params)
    render_success(OrderBlueprint.render_as_json(@order), "common.updated")
  else
    handle_response(@order)
  end
end
  def cancel
    order = Order.accessible_by(current_ability).find(params[:id])

    unless order.status == "pending"
      return render_error(
        "common.operation_failed",
        "Order cannot be cancelled unless it is pending",
        :unprocessable_entity
      )
    end

    order.release_inventory!
    order.update!(status: "cancelled")

    render_success(
      OrderBlueprint.render_as_json(order),
      "order_cancelled"
    )
  end
      private

      def order_params
        if params[:order].present?
          params.require(:order).permit(
            :coupon_code,
            :address_id,
            shipping_address: %i[full_name email phone address city state zip_code]
          )
        else
          ActionController::Parameters.new
        end
      end

      def update_params
        params.require(:order).permit(:status, :payment_status)
      end
      def valid_status_transition?(current_status, new_status)
  allowed_transitions = {
    "pending" => ["confirmed", "cancelled"],
    "confirmed" => ["shipped", "cancelled"],
    "shipped" => ["delivered"],
    "delivered" => [],
    "cancelled" => []
  }

  allowed_transitions[current_status]&.include?(new_status)
end
      def build_items
        items = params[:items]

        if items.blank?
          @order.errors.add(:base, "Items required")
          return false
        end

        items.each do |item|
          product = Product.find_by(id: item[:product_id])
          return false unless product

          variant = product.variants.find_by(id: item[:product_variant_id])
          return false unless variant

          quantity = item[:quantity].to_i
          return false if quantity < 1

          if quantity > variant.stock
            @order.errors.add(:base, "Only #{variant.stock} items available for #{product.name}")
            return false
          end

          @order.order_items.build(
            product_id: product.id,
            product_variant_id: variant.id,
            price: variant.price,
            quantity: quantity
          )
        end

        true
      end

      def assign_order_owner!
        owner = current_user || guest_checkout_user
        return unless owner

        @order.organization = owner.organization
        @order.user = owner
      end

      def guest_checkout_user
        return @guest_checkout_user if defined?(@guest_checkout_user)

        organization = guest_checkout_organization
        return @guest_checkout_user = nil unless organization

        guest_email = "guest-orders+#{organization.slug}@example.local"

        @guest_checkout_user = User.find_or_create_by!(email_address: guest_email) do |user|
          generated_password = SecureRandom.hex(16)
          user.password = generated_password
          user.password_confirmation = generated_password
          user.role = :customer
          user.organization = organization
          user.name = "#{organization.name} Guest Checkout"
        end
      end

      def guest_checkout_organization
        @guest_checkout_organization ||= begin
          first_item = Array(params[:items]).first
          product = Product.find_by(id: first_item&.[](:product_id) || first_item&.[]("product_id"))
          product&.organization
        end
      end

      def guest_shipping_address
        shipping_address = order_params[:shipping_address]
        if shipping_address.respond_to?(:to_unsafe_h)
          shipping_address.to_unsafe_h.stringify_keys
        elsif shipping_address.respond_to?(:to_h)
          shipping_address.to_h.stringify_keys
        elsif shipping_address.is_a?(Hash)
          shipping_address.stringify_keys
        else
          {}
        end
      end

      def serialize_address(address)
        address.to_json
      end
    end
  end
end