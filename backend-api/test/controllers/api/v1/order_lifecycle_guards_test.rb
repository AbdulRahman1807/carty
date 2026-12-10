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

      test "an order that would total less than ₹1 is refused, holding no stock or coupon" do
        ShippingCalculator.free_shipping_threshold = 1
        coupon = Coupon.create!(org_id: @org.id, code: "GIVEAWAY", discount_type: "percentage", discount_value: 100)
        stock = @variant.stock

        assert_no_difference -> { Order.count } do
          post api_v1_orders_url,
               params: { order: { shipping_address: @address, coupon_code: coupon.code }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }] },
               headers: @headers, as: :json
        end
        assert_response :unprocessable_entity
        assert_match "at least ₹1.00", response.parsed_body["error"]
        assert_equal stock, @variant.reload.stock
        assert_equal 0, coupon.coupon_redemptions.count
      ensure
        ShippingCalculator.reset_configuration!
      end

      # --- Cancelling an order under payment review --------------------------------------

      # A placed order of 2 units, moved to `before_review` and then flagged for review.
      def reviewed_order(before_review:)
        place_order(quantity: 2)
        order = Order.find(response.parsed_body.dig("data", "id"))
        order.update_columns(status: before_review, payment_status: "paid")
        order.update_columns(shipped_at: 1.day.ago) if before_review.in?(%w[shipped delivered])
        order.reload.flag_payment_review!(reason: "refund_discrepancy")
        order
      end

      test "an order flagged for review after it shipped can't be cancelled, and its stock is not put back" do
        order = reviewed_order(before_review: "delivered")
        stock = @variant.reload.stock
        assert_not_includes order.team_next_statuses, "cancelled"

        patch cancel_api_v1_order_url(order), params: { reason: "Refund dispute" }, headers: @admin_headers, as: :json

        assert_response :unprocessable_entity
        assert_match "already shipped", response.parsed_body["error"]
        assert_equal stock, @variant.reload.stock
        assert_equal "payment_requires_review", order.reload.status
      end

      test "a customer can't cancel an order under payment review; the store team can, before it ships" do
        order = reviewed_order(before_review: "confirmed")
        stock = @variant.reload.stock

        patch cancel_api_v1_order_url(order), headers: @headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "payment_requires_review", order.reload.status

        patch cancel_api_v1_order_url(order), params: { reason: "Payment mismatch" }, headers: @admin_headers, as: :json
        assert_response :success
        assert_equal "cancelled", order.reload.status
        assert_equal stock + 2, @variant.reload.stock
      end

      # --- A payment that arrives after the order expired --------------------------------

      # An order placed with `quantity` units (and the coupon, if given), left to expire, then
      # paid late: it is flagged for review with its stock and coupon already released.
      def late_paid_order(quantity: 2, coupon: nil)
        post api_v1_orders_url,
             params: { order: { shipping_address: @address, coupon_code: coupon&.code }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: quantity }] },
             headers: @headers, as: :json
        assert_response :created
        order = Order.find(response.parsed_body.dig("data", "id"))
        order.expire!
        payment = order.payments.create!(provider: "razorpay", payment_reference: "order_late_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")
        order.with_lock { payment.with_lock { PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: "pay_late_#{payment.id}") } }
        order.reload
        assert_equal "payment_requires_review", order.status
        assert order.inventory_released?
        order
      end

      test "resolving a late payment takes back the stock the expired order released" do
        stock = @variant.reload.stock
        order = late_paid_order(quantity: 2)
        assert_equal stock, @variant.reload.stock, "expiry put the units back"

        patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json

        assert_response :success
        assert_equal stock - 2, @variant.reload.stock
        assert_not order.reload.inventory_released?
        assert_equal "confirmed", order.status
      end

      test "a late payment can't be resolved once its units have sold, and nothing changes" do
        order = late_paid_order(quantity: 2)
        @variant.update!(stock: 1)

        patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json

        assert_response :unprocessable_entity
        assert_match "Only 1", response.parsed_body["error"]
        assert_equal 1, @variant.reload.stock
        assert_equal "payment_requires_review", order.reload.status
        assert order.inventory_released?
      end

      test "resolving a late payment counts its coupon again, or refuses when the coupon's limit is used up" do
        coupon = Coupon.create!(org_id: @org.id, code: "LATE#{SecureRandom.hex(2).upcase}", discount_type: "fixed_amount", discount_value: 5, max_redemptions: 2)
        order = late_paid_order(quantity: 1, coupon: coupon)
        assert order.coupon_redemption.released?

        other = Order.create!(user: users(:admin), organization: @org, shipping_address: "{}")
        CouponRedemption.create!(coupon: coupon, order: other, user: users(:admin), discount_amount: 5, status: "confirmed")
        CouponRedemption.create!(coupon: coupon, order: Order.create!(user: users(:staff), organization: @org, shipping_address: "{}"),
                                 user: users(:staff), discount_amount: 5, status: "confirmed")
        patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json
        assert_response :unprocessable_entity
        assert_match(/coupon/i, response.parsed_body["error"])
        assert order.coupon_redemption.reload.released?

        other.coupon_redemption.release!
        patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: @admin_headers, as: :json
        assert_response :success
        assert order.coupon_redemption.reload.confirmed?
      end
    end
  end
end
