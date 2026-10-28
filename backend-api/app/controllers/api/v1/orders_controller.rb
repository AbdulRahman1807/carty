# app/controllers/api/v1/orders_controller.rb
module Api
  module V1
    class OrdersController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:create, :preview, :show, :timeline, :cancel]
      load_and_authorize_resource
      skip_load_and_authorize_resource only: [:create, :preview, :show, :timeline, :cancel]
      before_action :set_order, only: [:show, :timeline, :cancel]

      def index
        scope = Order.accessible_by(current_ability).includes(:user, order_items: :product)

        # Filters
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(payment_status: params[:payment_status]) if params[:payment_status].present?

        if params[:search].present?
          term = "%#{params[:search].to_s.strip}%"
          scope = scope.left_joins(:user).where(
            "orders.order_number ILIKE :term OR orders.tracking_number ILIKE :term OR orders.carrier_name ILIKE :term OR users.name ILIKE :term OR users.email_address ILIKE :term",
            term: term
          )
        end

        if params[:from_date].present?
          from_time = Time.zone.parse(params[:from_date]) rescue nil
          scope = scope.where("orders.created_at >= ?", from_time) if from_time
        end

        if params[:to_date].present?
          to_time = Time.zone.parse(params[:to_date]) rescue nil
          scope = scope.where("orders.created_at <= ?", to_time.end_of_day) if to_time
        end

        orders = scope.order(created_at: :desc)
                      .paginate(page: params[:page] || 1, per_page: params[:per_page] || 10)

        view_mode = current_user&.admin? ? :admin : :default

        render_success(
          {
            data: OrderBlueprint.render_as_json(orders, view: view_mode),
            meta: {
              current_page: orders.current_page,
              per_page: orders.per_page,
              total_pages: orders.total_pages,
              total_count: orders.total_entries,
              total_revenue: scope.where(payment_status: "paid").sum(:total).to_f,
              pending_count: scope.where(status: "pending").count,
              completed_count: scope.where(status: "delivered").count
            }
          }
        )
      end

      def show
        return unless authorize_order_access!

        view_mode = current_user&.admin? ? :admin : :default
        render_success(OrderBlueprint.render_as_json(@order, view: view_mode))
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

        org = Current.store || current_user&.organization
        unless org
          return render_error("common.bad_request", "Store context required for preview", :bad_request)
        end

        is_store_admin = current_user.present? && current_user.admin? && current_user.org_id == org.id
        if org.draft? && !is_store_admin
          return render_error("common.forbidden", "This store is currently in draft mode and not accepting orders", :forbidden)
        end

        # Store catalog item validation: Every item must belong to this store's catalog
        items_list = items.is_a?(Array) ? items : [items]
        items_list.each do |item|
          p_id = item[:product_id] || item["product_id"]
          pv_id = item[:product_variant_id] || item["product_variant_id"]

          product = Product.where(org_id: org.id).find_by(id: p_id)
          unless product
            return render_error("common.not_found", "Product not found in this store", :not_found)
          end

          if pv_id.present?
            variant = product.variants.find_by(id: pv_id)
            unless variant
              return render_error("common.not_found", "Product variant not found in this store", :not_found)
            end
          end
        end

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

        if @order.organization.draft?
          @order.errors.add(:base, "This store is currently in draft mode and not accepting orders")
          return handle_response(@order)
        end

        gateway = RazorpayGateway.for_store(@order.organization)
        if Rails.env.production? && !gateway&.configured?
          @order.errors.add(:base, "Payment gateway is not configured for this store")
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

          rendered_order = OrderBlueprint.render_as_json(@order)
          @order.raw_guest_token = nil

          render_success(
            rendered_order,
            "common.created",
            nil,
            :created
          )
        else
          handle_response(@order)
        end
      end

      def update
        unless current_user&.admin? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Only administrators can update order fulfillment status", :forbidden)
        end

        new_status = update_params[:status]
        if new_status.blank?
          return render_error("common.validation_error", "Status parameter is required", :bad_request)
        end

        unless @order.valid_status_transition?(new_status)
          return render_error(
            "common.operation_failed",
            "Invalid order status transition from '#{@order.status}' to '#{new_status}'",
            :unprocessable_entity
          )
        end

        begin
          case new_status
          when "processing"
            OrderFulfillmentService.mark_processing!(@order, actor: current_user, notes: params[:notes])
          when "shipped"
            carrier_name = params[:carrier_name].presence || @order.carrier_name
            tracking_number = params[:tracking_number].presence || @order.tracking_number
            tracking_url = params[:tracking_url].presence || @order.tracking_url
            OrderFulfillmentService.ship!(
              @order,
              carrier_name: carrier_name,
              tracking_number: tracking_number,
              tracking_url: tracking_url,
              actor: current_user,
              notes: params[:notes]
            )
          when "delivered"
            OrderFulfillmentService.deliver!(@order, actor: current_user, notes: params[:notes])
          when "cancelled"
            OrderCancellationService.cancel!(@order, actor: current_user, reason: params[:notes])
          else
            @order.with_lock do
              from = @order.status
              @order.update!(status: new_status)
              @order.record_fulfillment_event!(
                event_type: "status_change",
                from_status: from,
                to_status: new_status,
                actor: current_user,
                notes: params[:notes]
              )
            end
          end

          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "common.updated")
        rescue OrderFulfillmentService::FulfillmentError, OrderCancellationService::CancellationError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # POST/PATCH /api/v1/orders/:id/processing
      def processing
        unless current_user&.admin? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Admin access required", :forbidden)
        end

        begin
          OrderFulfillmentService.mark_processing!(@order, actor: current_user, notes: params[:notes])
          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "common.updated")
        rescue OrderFulfillmentService::FulfillmentError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # POST/PATCH /api/v1/orders/:id/ship
      def ship
        unless current_user&.admin? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Admin access required", :forbidden)
        end

        carrier_name = params[:carrier_name].presence || params.dig(:order, :carrier_name)
        tracking_number = params[:tracking_number].presence || params.dig(:order, :tracking_number)
        tracking_url = params[:tracking_url].presence || params.dig(:order, :tracking_url)
        notes = params[:notes].presence || params.dig(:order, :notes)

        begin
          OrderFulfillmentService.ship!(
            @order,
            carrier_name: carrier_name,
            tracking_number: tracking_number,
            tracking_url: tracking_url,
            actor: current_user,
            notes: notes
          )
          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "order_shipped")
        rescue OrderFulfillmentService::FulfillmentError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # POST/PATCH /api/v1/orders/:id/deliver
      def deliver
        unless current_user&.admin? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Admin access required", :forbidden)
        end

        begin
          OrderFulfillmentService.deliver!(@order, actor: current_user, notes: params[:notes])
          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "order_delivered")
        rescue OrderFulfillmentService::FulfillmentError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # GET /api/v1/orders/:id/timeline
      def timeline
        return unless authorize_order_access!

        events = @order.order_fulfillment_events.chronological
        view_mode = current_user&.admin? ? :admin : :customer

        render_success(OrderFulfillmentEventBlueprint.render_as_json(events, view: view_mode))
      end

      # GET /api/v1/orders/:id/fulfillment_events
      def fulfillment_events
        unless current_user&.admin? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Admin access required", :forbidden)
        end

        events = @order.order_fulfillment_events.chronological
        render_success(OrderFulfillmentEventBlueprint.render_as_json(events, view: :admin))
      end

      # POST /api/v1/orders/:id/return_request
      def return_request
        unless @order.user_id == current_user&.id
          return render_error("common.forbidden", "Not authorized to request return for this order", :forbidden)
        end

        reason = params[:reason].presence || params.dig(:order_return, :reason)
        items_payload = params[:items].presence || params.dig(:order_return, :items)
        notes = params[:notes].presence || params.dig(:order_return, :notes)

        begin
          ret = OrderReturnService.request_return!(
            order: @order,
            user: current_user,
            reason: reason,
            items_payload: items_payload,
            notes: notes
          )
          render_success(OrderReturnBlueprint.render_as_json(ret, view: :customer), "return_requested", nil, :created)
        rescue OrderReturnService::ReturnError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # PATCH /api/v1/orders/:id/cancel
      def cancel
        return unless authorize_order_access!

        reason = params[:reason].presence || params.dig(:order, :reason)
        actor = current_user || @order.user

        begin
          OrderCancellationService.cancel!(@order, actor: actor, reason: reason)
          render_success(
            OrderBlueprint.render_as_json(@order.reload),
            "order_cancelled"
          )
        rescue OrderCancellationService::CancellationError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      private

      def set_order
        target_org = current_user&.organization || Current.store || Organization.current_store
        return render_error("common.not_found", "Order not found", :not_found) unless target_org

        scope = Order.where(org_id: target_org.id)
        id_param = params[:id].to_s.strip
        @order = if id_param.match?(/\A\d+\z/)
                   scope.find_by(id: id_param) || scope.find_by(order_number: id_param)
                 else
                   scope.find_by(order_number: id_param)
                 end
        return render_error("common.not_found", "Order not found", :not_found) unless @order
      end

      def authorize_order_access!
        target_org = current_user&.organization || Current.store || Organization.current_store
        unless target_org && @order.org_id == target_org.id
          render_error("common.forbidden", "Not authorized to access this order", :forbidden)
          return false
        end

        if current_user.present?
          return true if current_user.admin? && @order.org_id == current_user.org_id
          return true if @order.user_id == current_user.id

          render_error("common.forbidden", "Not authorized to access this order", :forbidden)
          false
        else
          token = extract_guest_token
          if @order.guest? && @order.valid_guest_token?(token)
            true
          else
            render_error("common.unauthorized", "Valid guest order authorization token is required", :unauthorized)
            false
          end
        end
      end

      def extract_guest_token
        token = request.headers["X-Guest-Order-Token"].presence
        token = token.sub(/\ABearer\s+/i, "") if token.present?
        if token.blank? && (request.post? || request.patch? || request.put?)
          token = params[:guest_token].presence || params.dig(:order, :guest_token).presence
        end
        token&.strip
      end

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
        params.require(:order).permit(:status)
      end

      def valid_status_transition?(current_status, new_status)
        @order ? @order.valid_status_transition?(new_status) : Order::ALLOWED_TRANSITIONS[current_status]&.include?(new_status)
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

        @order.organization = Current.store || owner.organization
        @order.user = owner
      end

      def guest_checkout_user
        return @guest_checkout_user if defined?(@guest_checkout_user)

        organization = guest_checkout_organization
        return @guest_checkout_user = nil unless organization

        guest_email = "guest-orders+#{organization.slug}@example.local"

        @guest_checkout_user = User.find_or_create_by!(email_address: guest_email, org_id: organization.id) do |user|
          generated_password = SecureRandom.hex(16)
          user.password = generated_password
          user.password_confirmation = generated_password
          user.role = :customer
          user.organization = organization
          user.name = "#{organization.name} Guest Checkout"
        end
      end

      def guest_checkout_organization
        @guest_checkout_organization ||= (Current.store || current_user&.organization)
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