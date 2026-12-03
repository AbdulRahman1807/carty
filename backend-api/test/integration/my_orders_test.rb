# frozen_string_literal: true

require "test_helper"

# The profile's My Orders lists the signed-in user's own orders, for the store team too; the
# admin order list still shows the team every order in the store.
class MyOrdersTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:admin)
    @customer = users(:customer)
    @address = { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210", address: "12 MG Road",
                 city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
    @customer_order = place_order(@customer)
    @owner_order = place_order(@owner)
  end

  def place_order(user)
    items = [{ product_id: products(:tshirt).id, product_variant_id: product_variants(:tshirt_medium).id, quantity: 1 }]
    post api_v1_orders_url, params: { order: { shipping_address: @address, payment_method: "online" }, items: items },
                            headers: auth_headers_for(user), as: :json
    assert_response :created
    response.parsed_body.dig("data", "id")
  end

  def order_ids(user, **params)
    get api_v1_orders_url, params: params, headers: auth_headers_for(user)
    assert_response :success
    response.parsed_body.dig("data", "data").pluck("id")
  end

  test "mine=true gives the store team only their own orders" do
    assert_equal [@owner_order], order_ids(@owner, mine: true)
  end

  test "without mine the store team sees every order in the store" do
    assert_equal [@customer_order, @owner_order].sort, order_ids(@owner).sort
  end

  test "a customer sees only their own orders either way" do
    assert_equal [@customer_order], order_ids(@customer, mine: true)
    assert_equal [@customer_order], order_ids(@customer)
  end
end
