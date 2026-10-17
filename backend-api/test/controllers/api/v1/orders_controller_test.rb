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
      end

      test "placing an order with valid items decrements stock and calculates server-side totals" do
        initial_stock = @variant.stock

        post api_v1_orders_url, params: {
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
    end
  end
end
