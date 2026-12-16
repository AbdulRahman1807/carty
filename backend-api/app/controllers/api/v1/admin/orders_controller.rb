# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store team creates an order for a customer (a phone or WhatsApp order, say). Like a
      # Shopify draft order: the team chooses the customer, the delivery address and the items;
      # the server prices the order and takes the items out of stock. The order is placed by
      # OrderPlacement under the same rules as checkout, and is paid one of two ways:
      # - online (the default): the customer is emailed a link to pay through Razorpay, and the
      #   order stays unpaid, holding its stock, for Order::PAYMENT_REQUEST_VALID_FOR;
      # - cash on delivery, if the store offers it: the order is confirmed at once and the
      #   customer gets the usual confirmation email.
      class OrdersController < ApplicationController
        before_action :require_store_team!

        # POST /api/v1/admin/orders
        # { customer_id, address_id (one of the customer's saved addresses) | shipping_address,
        #   items: [{ product_id, product_variant_id, quantity }], expected_total,
        #   payment_method: "online" (default) | "cash_on_delivery" }
        def create
          store = current_store
          customer = User.where(org_id: store.id, role: "customer").without_guest_checkout.find_by(id: params[:customer_id])
          return render_error("common.not_found", "Choose a customer of this store", :not_found) unless customer

          if store.draft?
            return render_error("common.operation_failed", "Publish the store before taking orders", :unprocessable_entity)
          end

          shipping_address = delivery_address(customer)
          return render_error("common.not_found", "That address isn't one of the customer's saved addresses", :not_found) if shipping_address.nil?

          items = line_items_param(params[:items])
          return render_error("common.validation_error", "Add between 1 and #{Order::MAX_LINES} items to the order", :unprocessable_entity) unless items

          payment_method = params[:payment_method].presence || "online"
          order = Order.new(organization: store, user: customer, payment_method: payment_method)
          order.expires_at = Order::PAYMENT_REQUEST_VALID_FOR.from_now unless order.cash_on_delivery?
          placement = OrderPlacement.call(
            order: order,
            items: items,
            shipping_address: shipping_address,
            expected_total: params[:expected_total].presence,
            placed_by_store_team: true,
            actor: current_user
          )
          return render_record(order, nil, nil, placement.status) unless placement.placed?

          ActivityEvent.record!(
            action: "order.created_for_customer", actor: current_user, subject: order, store: store,
            metadata: { order_number: order.order_number, customer_name: customer.name, total: Inr.decimal(order.total),
                        payment_method: order.payment_method, }
          )
          # A cash-on-delivery order was confirmed by OrderPlacement, which sent its confirmation.
          Notifications.deliver_later("order_payment_request", order) unless order.cash_on_delivery?

          message = if order.cash_on_delivery?
            "Order #{order.order_number} created and confirmed. The courier collects #{Inr.format(order.total)} on delivery."
          else
            "Order #{order.order_number} created. #{customer.name} has been emailed a link to pay."
          end
          render_success(OrderBlueprint.render_as_json(order, view: :admin), "common.created", message, :created)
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
