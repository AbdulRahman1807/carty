# app/controllers/api/v1/orders_controller.rb
module Api
  module V1
    class OrdersController < ApplicationController
      include Paginatable
      include Authorization
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:create, :preview, :show, :timeline, :cancel, :invoice, :credit_note, :lookup]
      load_and_authorize_resource
      skip_load_and_authorize_resource only: [:create, :preview, :show, :timeline, :cancel, :invoice, :credit_note, :lookup]
      before_action :set_order, only: [:show, :timeline, :cancel, :invoice, :credit_note]

      def index
        visible_orders = Order.accessible_by(current_ability)
        # mine=true: only the signed-in user's own orders (the profile's My Orders). Without it the
        # store team gets every order in the store, as the admin order list needs.
        visible_orders = visible_orders.where(user_id: current_user.id) if ActiveModel::Type::Boolean.new.cast(params[:mine])
        scope = visible_orders.includes(:user, order_items: :product)

        # Filters
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(payment_status: params[:payment_status]) if params[:payment_status].present?
        scope = scope.where(payment_method: params[:payment_method]) if params[:payment_method].present?

        if params[:search].present?
          term = "%#{params[:search].to_s.strip}%"
          scope = scope.left_joins(:user).where(
            "orders.order_number ILIKE :term OR orders.tracking_number ILIKE :term OR orders.carrier_name ILIKE :term OR users.name ILIKE :term OR users.email_address ILIKE :term",
            term: term
          )
        end

        if params[:from_date].present?
          from_time = Time.zone.parse(params[:from_date]) rescue nil
          scope = scope.where(orders: { created_at: from_time.. }) if from_time
        end

        if params[:to_date].present?
          to_time = Time.zone.parse(params[:to_date]) rescue nil
          scope = scope.where(orders: { created_at: ..to_time.end_of_day }) if to_time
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
              total_revenue: net_revenue(visible_orders),
              pending_count: scope.where(status: "pending").count,
              completed_count: scope.where(status: "delivered").count,
            },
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
          params[:shipping_address].respond_to?(:to_unsafe_h) ? params[:shipping_address].to_unsafe_h : params[:shipping_address] # rubocop:disable Rails/StrongParametersExpect -- optional address, validated by OrderPlacement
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
          # Whether this order may be paid in cash on delivery (checkout offers it only then).
          quote[:cash_on_delivery] = CashOnDelivery.availability(
            organization: org, total: quote[:total], address: shipping_addr.presence
          ).as_json
          render_success(quote)
        rescue PricingService::PricingError => e
          render_error("common.operation_failed", e.message, :unprocessable_entity)
        end
      end

      def create
        # expected_total and address_id are read below; neither is a column on the order.
        @order = Order.new(order_params.except(:expected_total, :address_id))
        assign_order_owner!

        unless @order.user && @order.organization
          @order.errors.add(:base, "Unable to determine order owner")
          return handle_response(@order)
        end

        if @order.organization.draft?
          @order.errors.add(:base, "This store is currently in draft mode and not accepting orders")
          return handle_response(@order)
        end

        shipping_addr = nil
        addr_id = params[:address_id].presence || params.dig(:order, :address_id).presence
        if addr_id.present? && current_user
          saved_addr = current_user.addresses.find_by(id: addr_id)
          shipping_addr = saved_addr&.to_order_snapshot
        end
        shipping_addr ||= guest_shipping_address

        placement = OrderPlacement.call(
          order: @order,
          items: params[:items],
          shipping_address: shipping_addr,
          coupon_code: params[:coupon_code].presence || order_params[:coupon_code].presence,
          expected_total: order_params[:expected_total].presence || params[:expected_total].presence,
          require_contact_email: current_user.nil?,
          actor: current_user
        )
        return handle_response(@order, nil, nil, placement.status) unless placement.placed?

        # The cart is NOT cleared here for an online order: payment may still fail or be
        # abandoned. Purchased items leave the cart when the payment is confirmed
        # (PaymentConfirmation), or, for cash on delivery, once the order is placed.
        rendered_order = OrderBlueprint.render_as_json(@order)
        @order.raw_guest_token = nil
        render_success(rendered_order, "common.created", nil, :created)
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
            OrderFulfillmentService.mark_processing!(@order, actor: current_user, notes: update_detail(:notes))
          when "shipped"
            carrier_name = update_detail(:carrier_name) || @order.carrier_name
            tracking_number = update_detail(:tracking_number) || @order.tracking_number
            tracking_url = update_detail(:tracking_url) || @order.tracking_url
            OrderFulfillmentService.ship!(
              @order,
              carrier_name: carrier_name,
              tracking_number: tracking_number,
              tracking_url: tracking_url,
              actor: current_user,
              notes: update_detail(:notes)
            )
          when "delivered"
            OrderFulfillmentService.deliver!(@order, actor: current_user, notes: update_detail(:notes))
          when "cancelled"
            OrderCancellationService.cancel!(@order, actor: current_user, reason: update_detail(:notes))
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

      # PATCH /api/v1/orders/:id/return_to_origin
      # { reason, restock (default true) }: the courier couldn't deliver and brought it back.
      def return_to_origin
        unless current_user&.store_team? && @order.org_id == current_user.org_id
          return render_error("common.forbidden", "Store team access required", :forbidden)
        end

        restock = params[:restock].nil? ? true : ActiveModel::Type::Boolean.new.cast(params[:restock])
        begin
          OrderFulfillmentService.return_to_origin!(@order, actor: current_user, reason: params[:reason], restock: restock)
          render_success(OrderBlueprint.render_as_json(@order.reload, view: :admin), "common.updated")
        rescue OrderFulfillmentService::FulfillmentError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      LOOKUP_NOT_FOUND = "We couldn't find an order with those details. Check the order number and the email or phone you used."

      # POST /api/v1/orders/lookup  { order_number:, contact: (the email or phone used at checkout) }
      # Lets a guest open their order from another browser or device: the right order number and
      # contact give a token for that order (Order::GUEST_LOOKUP_TTL). Any mismatch gets the same
      # answer, so the lookup doesn't reveal which orders exist; Rack::Attack limits the tries.
      def lookup
        org = Current.store || Organization.current_store
        number = params[:order_number].to_s.strip.delete_prefix("#").upcase
        order = org && number.present? ? Order.where(org_id: org.id).find_by(order_number: number) : nil
        return render_error("common.not_found", LOOKUP_NOT_FOUND, :not_found) unless order&.placed_with_contact?(params[:contact])
        return render_error("common.forbidden", "This order was placed with an account. Sign in to see it.", :forbidden) unless order.guest?

        render_success({ order_number: order.order_number, guest_token: order.generate_token_for(:guest_lookup) })
      end

      # GET /api/v1/orders/:id/invoice
      # The GST tax invoice as a PDF (TaxInvoicePdf), for whoever may see the order: its customer,
      # a guest with the order's token, or the store team.
      def invoice
        return unless authorize_order_access!
        if @order.invoice_number.blank?
          return render_error("common.not_found", "The tax invoice is issued once the order is paid, or shipped for cash on delivery.", :not_found)
        end

        send_data TaxInvoicePdf.render(@order), filename: TaxInvoicePdf.filename(@order), type: "application/pdf", disposition: "attachment"
      end

      # GET /api/v1/orders/:id/credit_notes/:credit_note_id
      # One of the order's GST credit notes as a PDF (CreditNotePdf), for whoever may see the order.
      def credit_note
        return unless authorize_order_access!

        note = @order.credit_notes.find_by(id: params[:credit_note_id])
        return render_error("common.not_found", "Credit note not found", :not_found) unless note

        send_data CreditNotePdf.render(note), filename: CreditNotePdf.filename(note), type: "application/pdf", disposition: "attachment"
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

      # What the store has kept: every order that took payment, less the refunds that reached
      # customers. Unlike the other counts it ignores the list's filters.
      def net_revenue(orders)
        paid = orders.where(payment_status: %w[paid partially_refunded refunded])
        refunded = RefundOperation.processed.joins(:payment).where(payments: { order_id: paid.select(:id) }).sum(:amount)
        paid.sum(:total) - refunded
      end

      # Owner resolution of an order flagged "payment_requires_review" (late capture, amount
      # mismatch, refund discrepancy). Restoring a fulfillment state requires money received.
      def resolve_payment_review!(new_status)
        unless store_owner?
          render_error("common.forbidden", "Only the store owner can resolve a payment review", :forbidden)
          return false
        end

        unless Order.statuses_reached_by(:resolve_review).include?(new_status) && @order.may_resolve_review?
          render_error("common.operation_failed", "Cannot resolve payment review to '#{new_status}'", :unprocessable_entity)
          return false
        end

        unless @order.payment_status.in?(%w[paid partially_refunded])
          render_error("common.operation_failed", "Order has no captured payment; it can only be cancelled", :unprocessable_entity)
          return false
        end

        @order.with_lock do
          from = @order.status
          @order.resolve_review!(new_status.to_sym, actor: current_user, notes: update_detail(:notes))
          ActivityEvent.record!(
            action: "payment_review.resolved",
            actor: current_user,
            subject: @order,
            store: @order.organization,
            changes: { "status" => { "from" => from, "to" => new_status } },
            metadata: { notes: update_detail(:notes) }.compact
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
        render_error("common.not_found", "Order not found", :not_found) unless @order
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
          params.expect(order: [
            :coupon_code,
            :address_id,
            :expected_total,
            :payment_method,
            shipping_address: %i[full_name email phone address address_line_1 address_line_2 landmark city state zip_code postal_code country],
          ])
        else
          ActionController::Parameters.new
        end
      end

      def update_params
        params.expect(order: [:status, :carrier_name, :tracking_number, :tracking_url, :notes])
      end

      # A detail sent with a status change, inside "order" or (older clients) at the top level.
      def update_detail(key)
        update_params[key].presence || params[key].presence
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
    end
  end
end
