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
          zip_code: "560001"
        }
      end

      test "placing an order with valid items decrements stock and calculates server-side totals" do
        initial_stock = @variant.stock

        post api_v1_orders_url, params: {
          order: { shipping_address: @valid_address },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        json = JSON.parse(response.body)
        order_data = json["data"]
        assert_equal "pending", order_data["status"]
        assert_equal "unpaid", order_data["payment_status"]

        # Verify stock was decremented atomically
        assert_equal initial_stock - 2, @variant.reload.stock

        # Verify server calculated totals
        expected_subtotal = (2 * @variant.price).round(2)
        assert_equal expected_subtotal, order_data["subtotal"].to_f
      end

      test "placing an order with quantity exceeding stock rolls back and does not alter stock" do
        initial_stock = @variant.stock
        requested_qty = initial_stock + 10

        post api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: requested_qty }
          ]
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
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 0 }
          ]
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
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 3 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        order_id = JSON.parse(response.body)["data"]["id"]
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
              zip_code: "560001"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0 # Subtotal < 999
        expected_tax = (expected_subtotal * 0.18).round(2).to_f
        expected_total = (expected_subtotal + expected_shipping + expected_tax).round(2).to_f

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
              zip_code: "560001"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        # Subtotal: 1000.0 >= 999.0 -> free shipping
        assert_equal 1000.0, data["subtotal"].to_f
        assert_equal 0.0, data["shipping_fee"].to_f
        assert_equal 180.0, data["tax"].to_f
        assert_equal 1180.0, data["total"].to_f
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
              zip_code: "560001"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        expected_tax = (expected_subtotal * 0.18).round(2).to_f
        expected_total = (expected_subtotal + expected_shipping + expected_tax).round(2).to_f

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
              state: "Unknown",
              zip_code: "999999" # Blacklisted unserviceable pincode
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "unserviceable"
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
              zip_code: "560001"
            }
          },
          items: [
            {
              product_id: @product.id,
              product_variant_id: @variant.id,
              price: 25.00, # Client cart has stale price
              quantity: 2
            }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        # Subtotal must use 75.50 * 2 = 151.0, NOT 25.00 * 2
        assert_equal 151.0, data["subtotal"].to_f
        assert_equal 75.5, data["order_items"].first["price"].to_f
      end

      test "preview endpoint returns authoritative breakdown without persisting order" do
        initial_orders_count = Order.count

        post preview_api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ],
          shipping_address: {
            state: "Karnataka",
            city: "Bengaluru",
            zip_code: "560001"
          }
        }, headers: @headers, as: :json

        assert_response :success
        json = JSON.parse(response.body)
        data = json["data"]
        assert_equal true, data["serviceable"]
        assert_equal (2 * @variant.price).round(2).to_f, data["subtotal"]
        assert_equal 50.0, data["shipping_fee"]
        assert_equal ((2 * @variant.price) * 0.18).round(2).to_f, data["tax"]
        assert_equal initial_orders_count, Order.count # No order created
      end

      test "razorpay order creation amount matches persisted server total exactly in paise" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 Street",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        order_data = JSON.parse(response.body)["data"]
        order_id = order_data["id"]
        order_total = order_data["total"].to_f

        # Initiate Razorpay order
        post api_v1_payments_create_order_url, params: { order_id: order_id }, headers: @headers, as: :json
        assert_response :created

        payment_data = JSON.parse(response.body)["data"]
        expected_paise = (order_total * 100).round.to_i
        assert_equal expected_paise, payment_data["amount"]
      end

      # PRIORITY 1 — DISCOUNT MANIPULATION REGRESSION TESTS
      test "client-supplied discount parameter cannot reduce amount payable" do
        post api_v1_orders_url, params: {
          order: {
            discount: 50.0, # Attempted client discount manipulation
            shipping_address: @valid_address
          },
          discount: 50.0, # Attempted root discount manipulation
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        expected_tax = (expected_subtotal * 0.18).round(2).to_f
        expected_total = (expected_subtotal + expected_shipping + expected_tax).round(2).to_f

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
            shipping_address: @valid_address
          },
          subtotal: 5.0,
          total: 1.0,
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
          ]
        }, headers: @headers, as: :json

        assert_response :created
        data = JSON.parse(response.body)["data"]
        expected_subtotal = (2 * @variant.price).round(2).to_f
        expected_shipping = 50.0
        expected_tax = (expected_subtotal * 0.18).round(2).to_f
        expected_total = (expected_subtotal + expected_shipping + expected_tax).round(2).to_f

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
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with empty address hash is rejected with 422" do
        post api_v1_orders_url, params: {
          order: { shipping_address: {} },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with address missing street address is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "560001"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with address missing zip code is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka"
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "Delivery address with street address and zip code is required"
      end

      test "placing an order with malformed 5-digit postal code is rejected with 422" do
        post api_v1_orders_url, params: {
          order: {
            shipping_address: {
              address: "123 MG Road",
              city: "Bengaluru",
              state: "Karnataka",
              zip_code: "12345" # Malformed: less than 6 digits
            }
          },
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ]
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "Invalid 6-digit postal code format"
      end

      test "preview endpoint with unserviceable pincode returns serviceable false and error" do
        post preview_api_v1_orders_url, params: {
          items: [
            { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
          ],
          shipping_address: {
            address: "123 MG Road",
            city: "Bengaluru",
            state: "Karnataka",
            zip_code: "999999" # Blacklisted unserviceable
          }
        }, headers: @headers, as: :json

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal false, json.dig("data", "serviceable")
        assert_includes json.dig("data", "error_message"), "unserviceable"
      end
    end
  end
end
