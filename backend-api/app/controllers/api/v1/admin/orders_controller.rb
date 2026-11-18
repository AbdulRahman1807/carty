# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store team creates an order for a customer (a phone or WhatsApp order, say). Like a
      # Shopify draft order: the team chooses the customer, the delivery address and the items;
      # the server prices the order, takes the items out of stock and emails the customer a link
      # to pay online. The order is placed by OrderPlacement under the same rules as checkout,
      # and is paid through Razorpay like any other; it stays unpaid, holding its stock, for
      # Order::PAYMENT_REQUEST_VALID_FOR.
      class OrdersController < ApplicationController
        include ResponseRenderingConcern

        before_action :require_store_team!

        # POST /api/v1/admin/orders
        # { customer_id, address_id (one of the customer's saved addresses) | shipping_address,
        #   items: [{ product_id, product_variant_id, quantity }], expected_total }
        def create
          store = current_store
          customer = User.where(org_id: store.id, role: "customer").without_guest_checkout.find_by(id: params[:customer_id])
          return render_error("common.not_found", "Choose a customer of this store", :not_found) unless customer

          if store.draft?
            return render_error("common.operation_failed", "Publish the store before taking orders", :unprocessable_entity)
          end

          shipping_address = delivery_address(customer)
          return render_error("common.not_found", "That address isn't one of the customer's saved addresses", :not_found) if shipping_address.nil?

          order = Order.new(organization: store, user: customer, expires_at: Order::PAYMENT_REQUEST_VALID_FOR.from_now)
          placement = OrderPlacement.call(
            order: order,
            items: params[:items],
            shipping_address: shipping_address,
            expected_total: params[:expected_total].presence,
            placed_by_store_team: true
          )
          return handle_response(order, nil, nil, placement.status) unless placement.placed?

          ActivityEvent.record!(
            action: "order.created_for_customer", actor: current_user, subject: order, store: store,
            metadata: { order_number: order.order_number, customer_name: customer.name, total: Inr.decimal(order.total) }
          )
          Notifications.deliver_later("order_payment_request", order)

          render_success(OrderBlueprint.render_as_json(order, view: :admin), "common.created",
                         "Order #{order.order_number} created. #{customer.name} has been emailed a link to pay.", :created)
        end

        private

        # The customer's saved address (address_id), or one typed in by the team. nil when the
        # address_id is not the customer's.
        def delivery_address(customer)
          if params[:address_id].present?
            return customer.addresses.find_by(id: params[:address_id])&.to_order_snapshot
          end

          raw = params[:shipping_address]
          address = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
          address = address.to_h.stringify_keys.slice(*%w[full_name phone address landmark city state zip_code country])
          address["country"] = address["country"].to_s.strip.upcase.presence || "IN"
          address
        end
      end
    end
  end
end
