# app/controllers/api/v1/orders_controller.rb
module Api
  module V1
    class OrdersController < ApplicationController
      include Paginatable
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

        orders = paginate(scope.order(created_at: :desc))

        view_mode = current_user&.store_team? ? :admin : :default

        render_success(
          {
            data: OrderBlueprint.render_as_json(orders, view: view_mode),
            meta: {
              current_page: orders.current_page,
              per_page: orders.per_page,
              total_pages: orders.total_pages,
              total_count: orders.total_entries,
              total_revenue: scope.where(payment_status: "paid").sum(:total),
              pending_count: scope.where(status: "pending").count,
              completed_count: scope.where(status: "delivered").count
            }
          }
        )
      end

      def show
        return unless authorize_order_access!

        # Read-only: an order past its payment window is reported via `is_expired`; releasing its
        # stock is ExpireUnpaidOrdersJob's job (and payments#create_order's, before any payment).
        view_mode = current_user&.store_team? ? :admin : :default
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

        is_store_admin = current_user.present? && current_user.store_team_of?(org)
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

          unless product.status == "active"
            return render_error("common.operation_failed", "#{product.name} is no longer available for purchase", :unprocessable_entity)
          end

          if pv_id.present? && pv_id.to_i > 0
            variant = product.variants.find_by(id: pv_id)
            unless variant
              return render_error("common.not_found", "Product variant not found in this store", :not_found)
            end

            unless variant.is_active?
              return render_error("common.operation_failed", "#{variant.name.presence || product.name} is no longer available", :unprocessable_entity)
            end
          elsif product.variants.count == 1
            variant = product.variants.first
            unless variant.is_active?
              return render_error("common.operation_failed", "#{variant.name.presence || product.name} is no longer available", :unprocessable_entity)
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
        @order = Order.new(order_params.except(:expected_total))
        assign_order_owner!

        unless @order.user && @order.organization
          @order.errors.add(:base, "Unable to determine order owner")
          return handle_response(@order)
        end

        if @order.organization.draft?
          @order.errors.add(:base, "This store is currently in draft mode and not accepting orders")
          return handle_response(@order)
        end

        if GstCalculator.registration_status(@order.organization) == :missing
          Rails.logger.error("[orders#create] refused: store #{@order.organization.slug} has no GST registration state (set business_settings.gst_state or legal.gstin, or mark the store gst_exempt)")
          @order.errors.add(:base, "This store can't accept orders yet because its GST registration isn't set up. Please try again later.")
          return handle_response(@order)
        end

        unless @order.user.guest?
          open_unpaid = Order.open_unpaid.where(user_id: @order.user_id, org_id: @order.org_id).count
          if open_unpaid >= Order::MAX_OPEN_UNPAID_ORDERS_PER_USER
            @order.errors.add(:base, "You have #{open_unpaid} unpaid orders awaiting payment. Please complete or cancel them before placing a new order.")
            return handle_response(@order, nil, nil, :too_many_requests)
          end
        end

        gateway = RazorpayGateway.for_store(@order.organization)
        unless gateway&.configured?
          Rails.logger.error("[orders#create] refused: Razorpay keys are not set (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET)")
          @order.errors.add(:base, "This store can't accept payments right now. Please try again later.")
          return handle_response(@order)
        end

        shipping_addr = nil
        addr_id = params[:address_id].presence || params.dig(:order, :address_id).presence
        if addr_id.present? && current_user
          saved_addr = current_user.addresses.find_by(id: addr_id)
          shipping_addr = saved_addr&.to_order_snapshot
        end
        shipping_addr ||= guest_shipping_address
        country = shipping_addr["country"].to_s.strip.upcase.presence || "IN"
        meta = AddressMetadata.for_country(country)
        postal_val = shipping_addr["zip_code"].presence || shipping_addr["postal_code"].presence
        if shipping_addr.blank? || shipping_addr["address"].blank? || (meta[:postal_required] && postal_val.blank?)
          @order.errors.add(:base, "Delivery address with street address and zip code is required to place an order")
          return handle_response(@order)
        end

        addr_errors = validate_shipping_address(shipping_addr)
        if addr_errors.any?
          addr_errors.each { |err| @order.errors.add(:base, err) }
          return handle_response(@order)
        end

        # A guest has no account email: without one, the confirmation and tax invoice would go
        # nowhere. (Its format is checked by validate_shipping_address.)
        if current_user.nil? && shipping_addr["email"].to_s.strip.blank?
          @order.errors.add(:base, "Please enter your email address so we can send your order confirmation and invoice")
          return handle_response(@order)
        end

        # Serviceability check for physical delivery
        svc = ShippingCalculator.serviceability(shipping_addr, Current.store)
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

          # Lock every stock row this order can touch up front, in ascending id order. Locking
          # them one by one in the order the request lists them lets two concurrent orders for the
          # same items (listed differently) each hold one row and wait for the other: a deadlock.
          # The per-item lock! calls below then re-lock rows this transaction already holds.
          explicit_variant_ids = items.filter_map { |i| (i[:product_variant_id] || i["product_variant_id"]).to_i }.select(&:positive?)
          implicit_product_ids = items.reject { |i| (i[:product_variant_id] || i["product_variant_id"]).to_i.positive? }
                                      .filter_map { |i| (i[:product_id] || i["product_id"]).to_i }.select(&:positive?)
          ProductVariant.where(id: explicit_variant_ids).or(ProductVariant.where(product_id: implicit_product_ids))
                        .order(:id).lock.pluck(:id)

          items.each do |item|
            product = Product.find_by(id: item[:product_id] || item["product_id"])
            unless product
              @order.errors.add(:base, "Product not found")
              raise ActiveRecord::Rollback
            end

            unless product.status == "active"
              @order.errors.add(:base, "#{product.name} is no longer available for purchase")
              raise ActiveRecord::Rollback
            end

            if product.org_id != @order.org_id
              @order.errors.add(:base, "All items must belong to the same store")
              raise ActiveRecord::Rollback
            end

            variant_id = item[:product_variant_id] || item["product_variant_id"]
            variant = if variant_id.present? && variant_id.to_i > 0
              product.variants.find_by(id: variant_id)
            elsif product.variants.count == 1
              product.variants.first
            end

            unless variant
              @order.errors.add(:base, "Variant not found")
              raise ActiveRecord::Rollback
            end

            unless variant.is_active?
              @order.errors.add(:base, "#{variant.name.presence || product.name} is no longer available for purchase")
              raise ActiveRecord::Rollback
            end

            qty = (item[:quantity] || item["quantity"]).to_i

            if qty < 1
              @order.errors.add(:base, "Invalid quantity")
              raise ActiveRecord::Rollback
            end

            if qty > Order::MAX_QUANTITY_PER_LINE
              @order.errors.add(:base, "You can order at most #{Order::MAX_QUANTITY_PER_LINE} units of #{product.name} per order")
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
              total: line_total,
              gst_rate: product.gst_rate || GstCalculator.store_default_rate(@order.organization),
              hsn_code: product.hsn_code
            )

            items_payload << {
              product_id: product.id,
              product_variant_id: variant.id,
              product_name: product.name,
              quantity: qty,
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

          if pricing[:total].to_d <= 0 && pricing[:subtotal].to_d > 0 && pricing[:discount].to_d < pricing[:subtotal].to_d
            @order.errors.add(:base, "Invalid order total calculated by store pricing engine")
            raise ActiveRecord::Rollback
          end

          expected_total = order_params[:expected_total].presence || params[:expected_total].presence
          if expected_total.present?
            expected_total_bd = BigDecimal(expected_total.to_s).round(2, BigDecimal::ROUND_HALF_UP)
            actual_total_bd = BigDecimal(pricing[:total].to_s).round(2, BigDecimal::ROUND_HALF_UP)
            if expected_total_bd != actual_total_bd
              @order.errors.add(
                :base,
                "Price update detected: The total amount has changed from #{Inr.format(expected_total_bd)} to #{Inr.format(actual_total_bd)}. Please review the updated amount before completing payment."
              )
              raise ActiveRecord::Rollback
            end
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
          # The cart is NOT cleared here: payment may still fail or be abandoned. Purchased
          # items leave the cart when the payment is confirmed (PaymentConfirmation).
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
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Only the store team can update order fulfillment status", :forbidden)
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
          if @order.payment_requires_review? && new_status != "cancelled"
            return unless resolve_payment_review!(new_status)

            return render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "common.updated")
          end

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
            # Payment confirmation and return states are owned by the payment and return
            # workflows; admins must not be able to set them directly.
            return render_error(
              "common.operation_failed",
              "Status '#{new_status}' cannot be set directly. Use the payment, return or cancellation workflow instead.",
              :unprocessable_entity
            )
          end

          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "common.updated")
        rescue OrderFulfillmentService::FulfillmentError, OrderCancellationService::CancellationError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # POST/PATCH /api/v1/orders/:id/processing
      def processing
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Store team access required", :forbidden)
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
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Store team access required", :forbidden)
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
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Store team access required", :forbidden)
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
        view_mode = current_user&.store_team? ? :admin : :customer

        render_success(OrderFulfillmentEventBlueprint.render_as_json(events, view: view_mode))
      end

      # GET /api/v1/orders/:id/fulfillment_events
      def fulfillment_events
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Store team access required", :forbidden)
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

      # Owner resolution of an order flagged "payment_requires_review" (late capture, amount
      # mismatch, refund discrepancy). Restoring a fulfillment state requires money received.
      def resolve_payment_review!(new_status)
        unless store_owner?
          render_error("common.forbidden", "Only the store owner can resolve a payment review", :forbidden)
          return false
        end

        unless Order::ALLOWED_TRANSITIONS["payment_requires_review"].include?(new_status)
          render_error("common.operation_failed", "Cannot resolve payment review to '#{new_status}'", :unprocessable_entity)
          return false
        end

        unless @order.payment_status.in?(%w[paid partially_refunded])
          render_error("common.operation_failed", "Order has no captured payment; it can only be cancelled", :unprocessable_entity)
          return false
        end

        @order.with_lock do
          from = @order.status
          @order.update!(status: new_status)
          @order.record_fulfillment_event!(
            event_type: "payment_review_resolved",
            from_status: from,
            to_status: new_status,
            actor: current_user,
            notes: params[:notes]
          )
          ActivityEvent.record!(
            action: "payment_review.resolved",
            actor: current_user,
            subject: @order,
            store: @order.organization,
            changes: { "status" => { "from" => from, "to" => new_status } },
            metadata: { notes: params[:notes].presence }.compact
          )
          # The customer was told the payment is under review; now confirm the order. Sent at
          # most once per order, so an order confirmed before it was flagged isn't re-confirmed.
          Notifications.deliver_later("order_confirmation", @order)
        end
        true
      end

      def set_order
        target_org = current_user&.organization || Current.store || Organization.current_store
        return render_error("common.not_found", "Order not found", :not_found) unless target_org

        scope = Order.where(org_id: target_org.id)
        id_param = params[:id].to_s.strip
        @order =
          if id_param.match?(/\A\d+\z/)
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
          return true if current_user.store_team? && @order.org_id == current_user.org_id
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
            :expected_total,
            shipping_address: %i[full_name email phone address address_line_1 address_line_2 landmark city state zip_code postal_code country]
          )
        else
          ActionController::Parameters.new
        end
      end

      def validate_shipping_address(addr)
        errs = []
        return errs if addr.blank?

        country = addr["country"].to_s.strip.upcase.presence || "IN"
        meta = AddressMetadata.for_country(country)

        zip = (addr["zip_code"] || addr["postal_code"]).to_s.strip
        if zip.present?
          unless AddressMetadata.postal_valid?(country, zip)
            if country == "IN"
              errs << "Invalid 6-digit postal code format. PIN code must be a valid 6-digit Indian postal code"
            else
              errs << "Invalid #{meta[:postal_label] || 'postal code'} format for #{meta[:name] || country}"
            end
          end
        end

        raw_phone = (addr["phone"] || addr["phone_number"]).to_s.strip
        if raw_phone.present?
          unless AddressMetadata.phone_valid?(country, raw_phone)
            if country == "IN"
              errs << "Phone number must be a valid 10-digit Indian mobile number"
            else
              errs << "Phone number is invalid for #{meta[:name] || country}"
            end
          end
        end

        email = addr["email"].to_s.strip
        if email.present? && !email.match?(URI::MailTo::EMAIL_REGEXP)
          errs << "Email address is invalid"
        end

        street = addr["address"].to_s.strip
        if street.present? && street.length < 3
          errs << "Street address must be at least 3 characters"
        end

        city = addr["city"].to_s.strip
        if city.present? && city.length < 2
          errs << "City is required"
        end

        state = addr["state"].to_s.strip
        if meta[:subdivision_required] && state.present? && state.length < 2
          errs << "#{meta[:subdivision_label] || 'State'} is required"
        end

        errs
      end

      def update_params
        params.require(:order).permit(:status)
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

        guest_email = "#{User::GUEST_CHECKOUT_EMAIL_PREFIX}#{organization.slug}@example.local"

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
        addr = if shipping_address.respond_to?(:to_unsafe_h)
          shipping_address.to_unsafe_h.stringify_keys
        elsif shipping_address.respond_to?(:to_h)
          shipping_address.to_h.stringify_keys
        elsif shipping_address.is_a?(Hash)
          shipping_address.stringify_keys
        else
          {}
        end
        if addr.present?
          addr["country"] = addr["country"].to_s.strip.upcase.presence || "IN"
          addr["zip_code"] = addr["zip_code"].presence || addr["postal_code"].presence
        end
        addr
      end

      def serialize_address(address)
        address.to_json
      end
    end
  end
end
