require "test_helper"

module Api
  module V1
    # Blockers 8 & 9: stock-hoarding limits on checkout, and order lifecycle enforcement
    # (no direct jumps to payment/return states, including by admins).
    class OrderLifecycleGuardsTest < ActionDispatch::IntegrationTest
      setup do
        @user = users(:customer)
        @admin = users(:admin)
        @org = organizations(:default)
        @product = products(:tshirt)
        @variant = product_variants(:tshirt_medium)
        @headers = auth_headers_for(@user)
        @admin_headers = auth_headers_for(@admin)
        @address = { full_name: "John Doe", email: "john@example.com", phone: "9876543210",
                     address: "123 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
      end

      def place_order(quantity: 1, headers: @headers, extra_headers: {})
        post api_v1_orders_url,
             params: { order: { shipping_address: @address }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: quantity }] },
             headers: headers.merge(extra_headers), as: :json
      end

      def new_order(status: "pending", payment_status: "unpaid")
        order = Order.create!(user: @user, organization: @org, shipping_address: "{}")
        order.update_columns(status: status, payment_status: payment_status)
        order
      end

      # --- Blocker 8: hoarding limits ---------------------------------------------------

      test "per-line quantity above the cap is rejected without touching stock" do
        stock = @variant.stock
        place_order(quantity: Order::MAX_QUANTITY_PER_LINE + 1)

        assert_response :unprocessable_entity
        assert_match "at most #{Order::MAX_QUANTITY_PER_LINE} units", response.parsed_body["error"]
        assert_equal stock, @variant.reload.stock
      end

      test "a customer cannot hold more than the allowed number of open unpaid orders" do
        Order::MAX_OPEN_UNPAID_ORDERS_PER_USER.times do
          place_order
          assert_response :created
        end

        stock = @variant.reload.stock
        place_order
        assert_response :too_many_requests
        assert_equal stock, @variant.reload.stock
      end

      test "order creation is throttled per IP" do
        Rack::Attack.enabled = true
        Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
        Rack::Attack.reset!
        limit = ENV.fetch("RATE_LIMIT_ORDER_CREATE_IP", 10).to_i

        limit.times do
          post api_v1_orders_url, params: { items: [] }, headers: { "REMOTE_ADDR" => "203.0.113.9" }, as: :json
          assert_not_equal 429, response.status
        end
        post api_v1_orders_url, params: { items: [] }, headers: { "REMOTE_ADDR" => "203.0.113.9" }, as: :json
        assert_response :too_many_requests
      ensure
        Rack::Attack.reset!
        Rack::Attack.enabled = false
      end

      # --- Blocker 9: lifecycle enforcement ---------------------------------------------

      test "model rejects transitions outside the lifecycle" do
        order = new_order(status: "pending")
        assert_not order.update(status: "shipped")
        assert_includes order.errors[:status].join, "cannot transition from 'pending' to 'shipped'"

        delivered = new_order(status: "delivered", payment_status: "paid")
        assert_not delivered.update(status: "cancelled")
        assert_not new_order(status: "cancelled").update(status: "confirmed")
      end

      test "system may flag any live order for payment review" do
        %w[pending confirmed shipped delivered cancelled].each do |status|
          order = new_order(status: status, payment_status: "paid")
          assert order.update(status: "payment_requires_review"), "should flag from #{status}"
        end
      end

      test "admin cannot confirm an unpaid order directly" do
        order = new_order(status: "pending")
        patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json

        assert_response :unprocessable_entity
        assert_equal "pending", order.reload.status
      end

      test "admin cannot set return states directly" do
        order = new_order(status: "return_requested", payment_status: "paid")
        patch api_v1_order_url(order), params: { order: { status: "return_approved" } }, headers: @admin_headers, as: :json

        assert_response :unprocessable_entity
        assert_equal "return_requested", order.reload.status
      end

      test "admin can resolve a payment review only when money was received" do
        unpaid = new_order(status: "payment_requires_review", payment_status: "unpaid")
        patch api_v1_order_url(unpaid), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "payment_requires_review", unpaid.reload.status

        paid = new_order(status: "payment_requires_review", payment_status: "paid")
        patch api_v1_order_url(paid), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json
        assert_response :success
        assert_equal "confirmed", paid.reload.status
        assert_equal "payment_review_resolved", paid.order_fulfillment_events.order(:created_at).last.event_type
      end
    end
  end
end
