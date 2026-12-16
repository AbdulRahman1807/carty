require "test_helper"

module Api
  module V1
    class OrdersControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = users(:customer)
        @admin = users(:admin)
        @org = organizations(:default)
        @product = products(:tshirt)
        @variant = product_variants(:tshirt_medium)
        @headers = auth_headers_for(@user)
        @valid_address = {
          full_name: "John Doe",
          email: "john@example.com",
          phone: "9876543210",
          address: "123 MG Road",
          city: "Bengaluru",
          state: "Karnataka",
          zip_code: "560001",
        }
      end

      test "admin order revenue counts partially refunded orders net of processed refunds, whatever the list filters" do
        admin_headers = auth_headers_for(@admin)
        revenue = lambda do |query = ""|
          get "/api/v1/orders#{query}", headers: admin_headers
          assert_response :success
          BigDecimal(response.parsed_body.dig("data", "meta", "total_revenue"))
        end
        order_with = lambda do |payment_status, total, status: "confirmed"|
          Order.create!(organization: @org, user: @user, order_number: "ORD-REV-#{SecureRandom.hex(4)}",
                        status: status, payment_status: payment_status, total: total)
        end
        refund = lambda do |order, amount, status|
          payment = Payment.create!(order: order, amount: order.total, currency: "INR", status: "completed",
                                    provider: "razorpay", gateway_payment_id: "pay_rev_#{SecureRandom.hex(4)}")
          RefundOperation.create!(payment: payment, amount: amount, currency: "INR", status: status,
                                  gateway_refund_id: "rfnd_rev_#{SecureRandom.hex(4)}", reason: "test",
                                  idempotency_key: "idem_rev_#{SecureRandom.hex(6)}")
        end

        before = revenue.call

        order_with.call("paid", 200)
        order_with.call("unpaid", 300)
        partial = order_with.call("partially_refunded", 1000)
        refund.call(partial, 400, "processed")
        refund.call(partial, 100, "failed") # never reached the customer: not deducted
        full = order_with.call("refunded", 500, status: "cancelled")
        refund.call(full, 500, "processed")

        assert_equal before + 200 + 600, revenue.call
        assert_equal before + 200 + 600, revenue.call("?status=cancelled&search=nomatch&from_date=2000-01-01&to_date=2000-01-02")
      end

      # The store's days are Indian days: 1 Dec starts at 00:00 IST (18:30 UTC on 30 Nov).
      test "the order list's date filters count whole days in India time" do
        tag = "ORD-DAY-#{SecureRandom.hex(3)}"
        placed_at = {
          "30 Nov 23:30 IST" => Time.utc(2026, 11, 30, 18, 0),
          "1 Dec 00:30 IST" => Time.utc(2026, 11, 30, 19, 0),
          "10 Dec 23:30 IST" => Time.utc(2026, 12, 10, 18, 0),
          "11 Dec 03:00 IST" => Time.utc(2026, 12, 10, 21, 30),
        }
        placed_at.each do |label, time|
          Order.create!(organization: @org, user: @user, order_number: "#{tag}-#{label.parameterize}", status: "confirmed",
                        payment_status: "paid", total: 100, created_at: time)
        end

        get "/api/v1/orders?search=#{tag}&from_date=2026-12-01&to_date=2026-12-10&per_page=50", headers: auth_headers_for(@admin)

        assert_response :success
        listed = response.parsed_body.dig("data", "data").pluck("order_number")
        assert_equal ["1 Dec 00:30 IST", "10 Dec 23:30 IST"].map { |label| "#{tag}-#{label.parameterize}" }.sort, listed.sort
      end

      test "placing an order with valid items decrements stock and calculates server-side totals" do
        initial_stock = @variant.stock

        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        json = response.parsed_body
        order_data = json["data"]
        assert_equal "pending", order_data["status"]
        assert_equal "unpaid", order_data["payment_status"]

        # Verify stock was decremented atomically
        assert_equal initial_stock - 2, @variant.reload.stock

        # Verify server calculated totals
        expected_subtotal = (2 * @variant.price).round(2)
        assert_equal expected_subtotal, order_data["subtotal"].to_f
      end

      test "coverage 7: the cart is kept until payment, then only the purchased quantity leaves it" do
        other_variant = @product.variants.create!(name: "Large", sku: "TEE-L-#{SecureRandom.hex(3)}", price: @variant.price, stock: 10, is_active: true)
        cart = @user.cart || @user.create_cart!(organization: @org)
        cart.cart_items.destroy_all
        cart.cart_items.create!(product: @product, product_variant: @variant, price: @variant.price, quantity: 3)
        cart.cart_items.create!(product: @product, product_variant: other_variant, price: @variant.price, quantity: 1)

        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
        }, headers: @headers, as: :json
        assert_response :created
        assert_equal [3, 1], cart.reload.cart_items.order(:id).pluck(:quantity), "an unpaid order must not empty the cart"

        order = Order.find(response.parsed_body.dig("data", "id"))
        payment = order.payments.create!(provider: "razorpay", payment_reference: "order_cart_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")
        Order.transaction { assert_equal :confirmed, PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: "pay_cart_1") }

        lines = cart.reload.cart_items.order(:id).map { |i| [i.product_variant_id, i.quantity] }
        assert_equal [[@variant.id, 1], [other_variant.id, 1]], lines, "only the 2 purchased units leave; other items stay"

        Order.transaction { assert_equal :already_completed, PaymentConfirmation.apply!(order: order.reload, payment: payment.reload, gateway_payment_id: "pay_cart_1") }
        assert_equal 2, cart.reload.cart_items.sum(:quantity), "a replayed confirmation removes nothing more"
      end

      test "placing an order with quantity exceeding stock rolls back and does not alter stock" do
        initial_stock = @variant.stock
        requested_qty = initial_stock + 10

        post api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: requested_qty },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        # Stock must remain completely unchanged
        assert_equal initial_stock, @variant.reload.stock
        assert_equal 0, Order.where(user: @user).count
      end

      test "placing an order with invalid quantity is rejected" do
        initial_stock = @variant.stock

        post api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 0 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        assert_equal initial_stock, @variant.reload.stock
      end

      test "customer cannot access or view another user's order" do
        # Create an order belonging to admin
        other_order = Order.create!(
          user: @admin,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )

        get api_v1_order_url(other_order), headers: @headers, as: :json

        # CanCanCan or Controller should reject access (403 Forbidden or 404 Not Found)
        assert_includes [403, 404], response.status
      end

      test "cancelling a pending order restores inventory stock" do
        # First create an order for 3 items
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 3 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        order_id = response.parsed_body["data"]["id"]
        stock_after_order = @variant.reload.stock

        # Now cancel the order
        patch cancel_api_v1_order_url(order_id), headers: @headers, as: :json
        assert_response :success

        # Stock must be restored by 3
        assert_equal stock_after_order + 3, @variant.reload.stock
        assert_equal "cancelled", Order.find(order_id).status
      end

      test "cancelling an order that is not pending is rejected" do
        order = Order.create!(
          user: @user,
          organization: @org,
          status: "shipped",
          payment_status: "paid",
          shipping_address: "{}"
        )

        patch cancel_api_v1_order_url(order.id), headers: @headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "shipped", order.reload.status
      end

      test "server calculates shipping fee when address is provided and subtotal is below threshold" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              full_name: "John Doe",
              email: "john@example.com",
              phone: "9876543210",
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0 # Subtotal < 999
        # Prices are GST-inclusive: GST is extracted from goods and shipping, not added on top.
        expected_tax = (inclusive_gst(expected_subtotal) + inclusive_gst(expected_shipping)).round(2)
        expected_total = (expected_subtotal + expected_shipping).round(2).to_f

        assert_equal expected_subtotal, data["subtotal"].to_f
        assert_equal expected_shipping, data["shipping_fee"].to_f
        assert_equal expected_tax, data["tax"].to_f
        assert_equal expected_total, data["total"].to_f
        assert data["pricing_details"].present?
        assert_equal "standard_flat_rate", data.dig("pricing_details", "shipping_details", "rule_applied")
      end

      test "server applies free shipping threshold when subtotal meets threshold" do
        # Set variant stock high enough
        @variant.update!(stock: 100, price: 500.0)

        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              full_name: "John Doe",
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        # Subtotal: 1000.0 >= 999.0 -> free shipping
        assert_equal 1000.0, data["subtotal"].to_f
        assert_equal 0.0, data["shipping_fee"].to_f
        assert_equal inclusive_gst(1000.0), data["tax"].to_f # GST included in the price
        assert_equal 1000.0, data["total"].to_f
        assert_equal "free_shipping_threshold", data.dig("pricing_details", "shipping_details", "rule_applied")
      end

      test "client-supplied shipping_fee, tax, and total parameters are strictly ignored" do
        post api_v1_orders_url, params: {
          order: {
            shipping_fee: 0.0, # Attempt to get free shipping
            tax: 0.0,          # Attempt to avoid tax
            total: 1.0,        # Attempt to set total
            shipping_address: {
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        # Prices are GST-inclusive: GST is extracted from goods and shipping, not added on top.
        expected_tax = (inclusive_gst(expected_subtotal) + inclusive_gst(expected_shipping)).round(2)
        expected_total = (expected_subtotal + expected_shipping).round(2).to_f

        # Server overrides all client values
        assert_equal expected_shipping, data["shipping_fee"].to_f
        assert_equal expected_tax, data["tax"].to_f
        assert_equal expected_total, data["total"].to_f
      end

      test "unserviceable or invalid pincode address is rejected with 422" do
        initial_orders_count = Order.count

        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "Blacklisted Area",
              city: "Unknown",
              state: "Karnataka",
              zip_code: "999999", # Blacklisted unserviceable pincode
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "we don't deliver to PIN code"
        assert_equal initial_orders_count, Order.count
      end

      test "price changes between cart addition and checkout uses authoritative current database price" do
        # Simulate price change in database before checkout
        @variant.update!(price: 75.50)

        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 Street",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            {
              product_id: @product.id,
              product_variant_id: @variant.id,
              price: 25.00, # Client cart has stale price
              quantity: 2,
            },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        # Subtotal must use 75.50 * 2 = 151.0, NOT 25.00 * 2
        assert_equal 151.0, data["subtotal"].to_f
        assert_equal 75.5, data["order_items"].first["price"].to_f
      end

      test "preview prices a line that names only a product with a single variant, as placing the order does" do
        product = Product.new(name: "One size #{SecureRandom.hex(3)}", category: @product.category, organization: @org, status: "active")
        product.variants.build(name: "Default", sku: "ONE-#{SecureRandom.hex(3)}", price: 300, stock: 5, is_active: true)
        product.save!

        post preview_api_v1_orders_url, params: {
          items: [{ product_id: product.id, quantity: 2 }],
          shipping_address: { state: "Karnataka", city: "Bengaluru", zip_code: "560001" },
        }, headers: @headers, as: :json

        assert_response :success
        assert_equal 600.0, response.parsed_body.dig("data", "subtotal").to_f
      end

      test "preview endpoint returns authoritative breakdown without persisting order" do
        initial_orders_count = Order.count

        post preview_api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
          shipping_address: {
            state: "Karnataka",
            city: "Bengaluru",
            zip_code: "560001",
          },
        }, headers: @headers, as: :json

        assert_response :success
        json = response.parsed_body
        data = json["data"]
        assert_equal true, data["serviceable"]
        assert_equal (2 * @variant.price).round(2), BigDecimal(data["subtotal"])
        assert_equal BigDecimal("50"), BigDecimal(data["shipping_fee"])
        assert_equal (inclusive_gst(2 * @variant.price) + inclusive_gst(50.0)).round(2), BigDecimal(data["tax"])
        assert_equal initial_orders_count, Order.count # No order created
      end

      test "razorpay order creation amount matches persisted server total exactly in paise" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 Street",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        order_data = response.parsed_body["data"]
        order_id = order_data["id"]
        order_total = order_data["total"].to_f

        # Initiate Razorpay order
        post api_v1_payments_create_order_url, params: { order_id: order_id }, headers: @headers, as: :json
        assert_response :created

        payment_data = response.parsed_body["data"]
        expected_paise = (order_total * 100).round.to_i
        assert_equal expected_paise, payment_data["amount"]
      end

      # PRIORITY 1 — DISCOUNT MANIPULATION REGRESSION TESTS
      test "client-supplied discount parameter cannot reduce amount payable" do
        post api_v1_orders_url, params: {
          order: {
            discount: 50.0, # Attempted client discount manipulation
            shipping_address: @valid_address,
          },
          discount: 50.0, # Attempted root discount manipulation
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        # Prices are GST-inclusive: GST is extracted from goods and shipping, not added on top.
        (inclusive_gst(expected_subtotal) + inclusive_gst(expected_shipping)).round(2)
        expected_total = (expected_subtotal + expected_shipping).round(2).to_f

        # Client discount was discarded; discount is 0.0 and total is unaffected
        assert_equal 0.0, data["discount"].to_f
        assert_equal expected_total, data["total"].to_f
      end

      test "client-supplied subtotal, tax, total, and pricing_details are completely ignored" do
        post api_v1_orders_url, params: {
          order: {
            subtotal: 5.0,
            tax: 0.0,
            total: 1.0,
            pricing_details: { total: 1.0, currency: "USD" },
            shipping_address: @valid_address,
          },
          subtotal: 5.0,
          total: 1.0,
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
          ],
        }, headers: @headers, as: :json

        assert_response :created
        data = response.parsed_body["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        # Prices are GST-inclusive: GST is extracted from goods and shipping, not added on top.
        expected_tax = (inclusive_gst(expected_subtotal) + inclusive_gst(expected_shipping)).round(2)
        expected_total = (expected_subtotal + expected_shipping).round(2).to_f

        assert_equal expected_subtotal, data["subtotal"].to_f
        assert_equal expected_shipping, data["shipping_fee"].to_f
        assert_equal expected_tax, data["tax"].to_f
        assert_equal expected_total, data["total"].to_f
        assert_equal "INR", data.dig("pricing_details", "currency")
      end

      # PRIORITY 2 — ADDRESS & SHIPPING ENFORCEMENT REGRESSION TESTS
      test "placing an order with absent address is rejected with 422" do
        post api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with empty address hash is rejected with 422" do
        post api_v1_orders_url, params: {
          order: { shipping_address: {} },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with address missing street address is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with address missing zip code is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with malformed 5-digit postal code is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "12345", # Malformed: less than 6 digits
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_includes json["error"], "Invalid 6-digit postal code format"
      end

      test "placing an order for a state that isn't an Indian state or union territory is rejected with 422" do
        post api_v1_orders_url, params: {
          order: { shipping_address: { address: "123 MG Road", city: "Bengaluru", state: "XX", zip_code: "560001" } },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "State or union territory not recognised"
      end

      test "the store team's order search treats % and _ as plain characters" do
        mine = Order.create!(user: @user, organization: @org, order_number: "ORD-LIKE-100%OFF", status: "pending", payment_status: "unpaid")
        other = Order.create!(user: @user, organization: @org, order_number: "ORD-LIKE-100XOFF", status: "pending", payment_status: "unpaid")

        get "/api/v1/orders", params: { search: "100%OFF", per_page: 50 }, headers: auth_headers_for(@admin)

        numbers = response.parsed_body.dig("data", "data").pluck("order_number")
        assert_includes numbers, mine.order_number
        assert_not_includes numbers, other.order_number
      end

      test "preview endpoint with unserviceable pincode returns serviceable false and error" do
        post preview_api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
          shipping_address: {
            address: "123 MG Road",
            city: "Bengaluru",
            state: "Karnataka",
            zip_code: "999999", # Blacklisted unserviceable
          },
        }, headers: @headers, as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal false, json.dig("data", "serviceable")
        assert_includes json.dig("data", "error_message"), "we don't deliver to PIN code"
      end

      # =========================================================================
      # PHASE 1: GUEST-ORDER AUTHORIZATION AND ACCESS SECURITY REGRESSION TESTS
      # =========================================================================

      test "all stock rows are locked in one id-ordered query before any per-item lock (no deadlock between orders)" do
        second = @product.variants.create!(name: "XL", sku: "TEE-XL-#{SecureRandom.hex(3)}", price: @variant.price, stock: 10, is_active: true)
        low, high = [@variant, second].sort_by(&:id)
        locks = []
        callback = ->(*, payload) { locks << payload[:sql] if payload[:sql].include?("FOR UPDATE") && payload[:sql].include?("product_variants") }

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          post api_v1_orders_url, params: {
            order: { shipping_address: @valid_address },
            # Listed highest id first: the order a customer happened to add them in.
            items: [{ product_id: @product.id, product_variant_id: high.id, quantity: 1 },
                    { product_id: @product.id, product_variant_id: low.id, quantity: 1 },],
          }, headers: @headers, as: :json
        end
        assert_response :created

        first_lock = locks.first
        assert_match(/ORDER BY "product_variants"\."id" ASC/, first_lock, "the first stock lock must be the id-ordered batch lock")
        assert_match(/"product_variants"\."id" IN \(/, first_lock)
      end

      test "guest checkout requires an email; the order then emails that address, never a placeholder" do
        guest_address = { full_name: "Guest Bob", phone: "9876543210", address: "1 Guest Lane", city: "Bengaluru", state: "Karnataka", zip_code: "560001" }
        stock = @variant.stock

        assert_no_difference -> { Order.count } do
          post api_v1_orders_url, params: { order: { shipping_address: guest_address },
                                            items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }], }, as: :json
        end
        assert_response :unprocessable_entity
        assert_match(/email address/i, response.parsed_body["error"])
        assert_equal stock, @variant.reload.stock

        post api_v1_orders_url, params: { order: { shipping_address: guest_address.merge(email: "not-an-email") },
                                          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }], }, as: :json
        assert_response :unprocessable_entity

        post api_v1_orders_url, params: { order: { shipping_address: guest_address.merge(email: "bob@example.com") },
                                          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }], }, as: :json
        assert_response :created
        assert_equal "bob@example.com", Order.find(response.parsed_body.dig("data", "id")).customer_email
      end

      test "guest checkout creation generates and returns guest_token in body only, persists only digest" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              full_name: "Guest Alice",
              email: "alice.guest@example.com",
              phone: "9876543210",
              address: "100 Guest Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001",
            },
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
          ],
        }, as: :json

        assert_response :created
        json = response.parsed_body
        data = json["data"]
        order_id = data["id"]
        guest_token = data["guest_token"]

        assert_not_nil guest_token, "guest_token must be present in creation response body"
        assert_equal 64, guest_token.length, "guest_token should be a 64-char hex string"
        assert_nil response.headers["X-Guest-Order-Token"], "guest_token must not be redundantly exposed in response header"

        order = Order.find(order_id)
        assert order.guest?, "order must identify as guest"
        assert_not_nil order.guest_token_digest, "digest must be persisted"
        assert_not_equal guest_token, order.guest_token_digest, "digest must not equal plaintext token"
        assert_equal Digest::SHA256.hexdigest(guest_token), order.guest_token_digest
      end

      test "unauthenticated caller without guest token cannot view guest order" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_id = response.parsed_body["data"]["id"]

        # Call GET show with no authentication and no guest token
        get api_v1_order_url(order_id), as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal "Valid guest order authorization token is required", json["error"]
      end

      test "unauthenticated caller cannot view a registered customer's order and is told to sign in" do
        order = Order.create!(organization: @org, user: @user, status: "pending", payment_status: "unpaid", shipping_address: "{}")

        get api_v1_order_url(order.order_number), as: :json

        assert_response :unauthorized
        assert_equal "Authentication required for this order", response.parsed_body["error"]
      end

      test "unauthenticated caller with invalid or tampered guest token cannot view guest order" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_id = response.parsed_body["data"]["id"]

        get api_v1_order_url(order_id), headers: { "X-Guest-Order-Token" => "wrong_tampered_token" }, as: :json

        assert_response :unauthorized
      end

      test "knowing order_number alone does not grant access to sensitive order details" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_number = response.parsed_body["data"]["order_number"]

        get api_v1_order_url(order_number), as: :json

        assert_response :unauthorized
      end

      test "legitimate guest customer with valid token can view their own order details without leaking token in show response" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        creation_data = response.parsed_body["data"]
        order_id = creation_data["id"]
        valid_token = creation_data["guest_token"]

        get api_v1_order_url(order_id), headers: { "X-Guest-Order-Token" => valid_token }, as: :json

        assert_response :ok
        show_data = response.parsed_body["data"]
        assert_equal order_id, show_data["id"]
        assert_equal creation_data["order_number"], show_data["order_number"]
        # Raw guest token must NOT be exposed in subsequent show lookups
        assert_nil show_data["guest_token"], "guest_token must not be returned in subsequent GET requests"
      end

      test "guest token for Order A cannot be used to view Order B" do
        # Create Order A
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        token_a = response.parsed_body["data"]["guest_token"]

        # Create Order B
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_b_id = response.parsed_body["data"]["id"]

        # Attempt to access Order B with Token A
        get api_v1_order_url(order_b_id), headers: { "X-Guest-Order-Token" => token_a }, as: :json

        assert_response :unauthorized
      end

      test "unauthenticated caller cannot access authenticated user order even if dummy token is supplied" do
        user_order = Order.create!(
          user: @user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        get api_v1_order_url(user_order.id), headers: { "X-Guest-Order-Token" => "some_token" }, as: :json

        assert_response :unauthorized
      end

      test "legitimate guest customer with valid token can view the order, but unauthorized cannot" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        creation_data = response.parsed_body["data"]
        order_id = creation_data["id"]
        valid_token = creation_data["guest_token"]

        # Without token -> unauthorized
        get api_v1_order_url(order_id), as: :json
        assert_response :unauthorized

        # With valid token -> success
        get api_v1_order_url(order_id), headers: { "X-Guest-Order-Token" => valid_token }, as: :json
        assert_response :ok
        assert_equal order_id, response.parsed_body.dig("data", "id")
      end

      test "legitimate guest customer with valid token can cancel pending order, while unauthorized cannot" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        creation_data = response.parsed_body["data"]
        order_id = creation_data["id"]
        valid_token = creation_data["guest_token"]

        # Without token -> unauthorized
        patch cancel_api_v1_order_url(order_id), params: { reason: "Mistake" }, as: :json
        assert_response :unauthorized
        assert_equal "pending", Order.find(order_id).status

        # With wrong token -> unauthorized
        patch cancel_api_v1_order_url(order_id), params: { reason: "Mistake" }, headers: { "X-Guest-Order-Token" => "bad_token" }, as: :json
        assert_response :unauthorized
        assert_equal "pending", Order.find(order_id).status

        # With valid token in header -> success
        patch cancel_api_v1_order_url(order_id), params: { reason: "Customer changed mind" }, headers: { "X-Guest-Order-Token" => valid_token }, as: :json
        assert_response :ok
        assert_equal "cancelled", Order.find(order_id).status
      end

      test "legacy guest order with nil guest_token_digest fails closed and rejects unauthenticated lookup" do
        guest_user = User.guest_checkout_for!(@org)
        legacy_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        legacy_order.update_columns(guest_token_digest: nil)
        assert_nil legacy_order.reload.guest_token_digest

        get api_v1_order_url(legacy_order.id), as: :json
        assert_response :unauthorized

        get api_v1_order_url(legacy_order.id), headers: { "X-Guest-Order-Token" => "some_token" }, as: :json
        assert_response :unauthorized
      end

      test "bearer prefix in X-Guest-Order-Token header is accepted for legitimate guest" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        creation_data = response.parsed_body["data"]
        order_id = creation_data["id"]
        valid_token = creation_data["guest_token"]

        get api_v1_order_url(order_id), headers: { "X-Guest-Order-Token" => "Bearer #{valid_token}" }, as: :json
        assert_response :ok
      end

      test "authenticated customer cannot bypass ownership checks by presenting guest token" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        creation_data = response.parsed_body["data"]
        order_id = creation_data["id"]
        valid_token = creation_data["guest_token"]

        # Authenticated customer (@headers) tries to access this guest order with guest token
        get api_v1_order_url(order_id), headers: @headers.merge("X-Guest-Order-Token" => valid_token), as: :json
        assert_response :forbidden
      end

      # =========================================================================
      # TENANT CONTEXT & CROSS-TENANT ISOLATION REGRESSION TESTS
      # =========================================================================

      test "unauthenticated guest request cannot access cross-tenant order even with valid token" do
        other_store = Organization.create!(
          name: "Other Boutique",
          slug: "other-boutique",
          is_active: true,
          status: "published"
        )
        other_guest_user = User.guest_checkout_for!(other_store)
        other_order = Order.create!(
          user: other_guest_user,
          organization: other_store,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_token = other_order.raw_guest_token
        assert other_token.present?

        # Request made to default store (@org) attempting to look up other_store's order
        get api_v1_order_url(other_order.id), headers: { "X-Guest-Order-Token" => other_token }, as: :json
        assert_response :not_found
        json = response.parsed_body
        assert_equal "Order not found", json["error"]

        # Also verify lookup by order_number fails
        get api_v1_order_url(other_order.order_number), headers: { "X-Guest-Order-Token" => other_token }, as: :json
        assert_response :not_found
      end

      test "cross-tenant guest order view and cancel requests are rejected with 404" do
        other_store = Organization.create!(
          name: "Other Boutique 2",
          slug: "other-boutique-2",
          is_active: true,
          status: "published"
        )
        other_guest_user = User.guest_checkout_for!(other_store)
        other_order = Order.create!(
          user: other_guest_user,
          organization: other_store,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_token = other_order.raw_guest_token

        # Cross-tenant view request
        get api_v1_order_url(other_order.id), headers: { "X-Guest-Order-Token" => other_token }, as: :json
        assert_response :not_found

        # Cross-tenant cancel request
        patch cancel_api_v1_order_url(other_order.id), params: { reason: "Cancel cross-store" }, headers: { "X-Guest-Order-Token" => other_token }, as: :json
        assert_response :not_found
        assert_equal "pending", other_order.reload.status
      end

      # =========================================================================
      # UX-01: GUEST ORDER CONFIRMATION & RECEIPT SECURITY INVARIANTS
      # =========================================================================

      test "UX-01: guest checkout creates order, returns guest token in body only, and enables receipt retrieval" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
        }, as: :json

        assert_response :created
        body = response.parsed_body
        order_data = body["data"]

        raw_token = order_data["guest_token"]
        assert raw_token.present?, "Guest checkout must provide guest_token in initial creation response"
        assert_nil response.headers["X-Guest-Order-Token"], "Must not leak raw token into HTTP response headers"

        order_number = order_data["order_number"]
        assert order_number.present?
        assert_equal "pending", order_data["status"]
        assert_equal "unpaid", order_data["payment_status"]

        # Guest receipt lookup by order_number with header token
        get api_v1_order_url(order_number), headers: { "X-Guest-Order-Token" => raw_token }, as: :json
        assert_response :ok

        receipt = response.parsed_body["data"]
        assert_equal order_number, receipt["order_number"]
        assert_equal 2, receipt["order_items"].first["quantity"]
        assert_nil receipt["user"], "UX-01: Internal pseudo-user must be omitted from guest receipt"
        assert_nil receipt["guest_token"], "Guest token must not be echoed back on subsequent GET lookups"

        # Lookup by numeric ID also succeeds with header token
        get api_v1_order_url(order_data["id"]), headers: { "X-Guest-Order-Token" => raw_token }, as: :json
        assert_response :ok
      end

      test "UX-01: guest order lookup without token or with invalid token returns 401" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_number = response.parsed_body["data"]["order_number"]

        # Missing token
        get api_v1_order_url(order_number), as: :json
        assert_response :unauthorized
        assert_equal "Valid guest order authorization token is required", response.parsed_body["error"]

        # Invalid/forged token
        get api_v1_order_url(order_number), headers: { "X-Guest-Order-Token" => "invalid_token_123" }, as: :json
        assert_response :unauthorized
      end

      test "UX-01: guest order lookup ignores query string token and rejects request to prevent referrer leakage" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, as: :json
        assert_response :created
        order_data = response.parsed_body["data"]
        order_number = order_data["order_number"]
        raw_token = order_data["guest_token"]

        # GET request with token in query string params[:guest_token] must NOT authorize
        get api_v1_order_url(order_number, guest_token: raw_token), as: :json
        assert_response :unauthorized, "Query-string tokens must be rejected on GET lookups"
      end

      test "viewing an order past its payment window does not change it (reads are side-effect free)" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, headers: @headers, as: :json
        order = Order.find(response.parsed_body.dig("data", "id"))
        order.update_columns(expires_at: 1.minute.ago)
        stock = @variant.reload.stock

        get api_v1_order_url(order), headers: @headers, as: :json
        assert_response :success
        assert_equal true, response.parsed_body.dig("data", "is_expired")
        assert_equal "pending", order.reload.status, "a GET must not cancel the order"
        assert_equal stock, @variant.reload.stock, "a GET must not release stock"

        ExpireUnpaidOrdersJob.perform_now
        assert_equal "cancelled", order.reload.status, "the scheduled job does the expiring"
        assert_equal stock + 1, @variant.reload.stock
      end

      test "UX-01: authenticated customer can retrieve their own order receipt with user details" do
        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
        }, headers: @headers, as: :json
        assert_response :created
        order_number = response.parsed_body["data"]["order_number"]

        get api_v1_order_url(order_number), headers: @headers, as: :json
        assert_response :ok
        receipt = response.parsed_body["data"]
        assert_equal order_number, receipt["order_number"]
        assert receipt["user"].present?, "Authenticated user receipt includes user profile"
        assert_equal @user.email_address, receipt["user"]["email_address"]
      end

      test "UX-01: authenticated customer cannot access another customer order by order_number" do
        other_customer = User.create!(
          email_address: "cust_other_#{SecureRandom.hex(4)}@example.com",
          password: "password123",
          role: :customer,
          name: "Other Cust",
          organization: @org
        )
        other_order = Order.create!(
          user: other_customer,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )

        get api_v1_order_url(other_order.order_number), headers: @headers, as: :json
        assert_response :forbidden
      end
    end
  end
end
