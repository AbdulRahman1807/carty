# frozen_string_literal: true

require "test_helper"

# Track your order: a guest opens their order in any browser with its number and the email or
# phone they used. Wrong details give nothing away, and tries are rate limited.
class GuestOrderLookupTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  NOT_FOUND = "We couldn't find an order with those details. Check the order number and the email or phone you used."

  setup do
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  def place_guest_order(email: "riya@example.com", phone: "9876543210")
    address = { full_name: "Riya Sen", email: email, phone: phone, address: "12 MG Road", city: "Mumbai", state: "Maharashtra", zip_code: "400001" }
    post api_v1_orders_url, params: { order: { shipping_address: address }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }] }, as: :json
    assert_response :created
    @original_token = response.parsed_body.dig("data", "guest_token")
    Order.find(response.parsed_body.dig("data", "id"))
  end

  def look_up(number, contact)
    post lookup_api_v1_orders_url, params: { order_number: number, contact: contact }, as: :json
  end

  def lookup_token
    response.parsed_body.dig("data", "guest_token")
  end

  test "the order number and email open a guest order in another browser" do
    order = place_guest_order

    look_up(" ##{order.order_number.downcase} ", "Riya@Example.com ")
    assert_response :success
    assert_equal order.order_number, response.parsed_body.dig("data", "order_number")

    get api_v1_order_url(order.order_number), headers: { "X-Guest-Order-Token" => lookup_token }
    assert_response :success
    assert_equal order.order_number, response.parsed_body.dig("data", "order_number")
  end

  test "the phone number works too, ignoring spaces and the country code" do
    order = place_guest_order

    look_up(order.order_number, "+91 98765 43210")

    assert_response :success
  end

  test "a wrong contact and an unknown order get the same answer" do
    order = place_guest_order

    look_up(order.order_number, "someone-else@example.com")
    assert_response :not_found
    assert_equal NOT_FOUND, response.parsed_body["error"]

    look_up(order.order_number, "98765")
    assert_response :not_found

    look_up("ORD-0000000000-FFFFFF", "riya@example.com")
    assert_response :not_found
    assert_equal NOT_FOUND, response.parsed_body["error"]
  end

  test "an order placed with an account sends the shopper to sign in" do
    customer = users(:customer)
    address = { full_name: "Asha", email: "asha@example.com", phone: "9123456780", address: "1 Hill Rd", city: "Mumbai", state: "Maharashtra", zip_code: "400001" }
    post api_v1_orders_url, params: { order: { shipping_address: address }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }] },
                            headers: auth_headers_for(customer), as: :json
    order = Order.find(response.parsed_body.dig("data", "id"))

    look_up(order.order_number, "asha@example.com")

    assert_response :forbidden
    assert_equal "This order was placed with an account. Sign in to see it.", response.parsed_body["error"]
  end

  test "a lookup token opens only its own order, and only for a day" do
    first = place_guest_order
    second = place_guest_order(email: "other@example.com")
    look_up(first.order_number, "riya@example.com")
    token = lookup_token

    get api_v1_order_url(second.order_number), headers: { "X-Guest-Order-Token" => token }
    assert_response :unauthorized

    travel Order::GUEST_LOOKUP_TTL + 1.minute do
      get api_v1_order_url(first.order_number), headers: { "X-Guest-Order-Token" => token }
      assert_response :unauthorized
    end
  end

  test "the token from checkout keeps working after a lookup" do
    order = place_guest_order
    look_up(order.order_number, "riya@example.com")

    get api_v1_order_url(order.order_number), headers: { "X-Guest-Order-Token" => @original_token }

    assert_response :success
  end

  test "an anonymized order can't be looked up or opened with an earlier lookup token" do
    order = place_guest_order
    look_up(order.order_number, "riya@example.com")
    token = lookup_token

    order.update_columns(guest_token_digest: nil) # what anonymizing an order's personal data does to guest access

    get api_v1_order_url(order.order_number), headers: { "X-Guest-Order-Token" => token }
    assert_response :unauthorized
  end

  test "guesses against one order are rate limited" do
    order = place_guest_order
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    freeze_time do
      5.times { look_up(order.order_number, "guess-#{SecureRandom.hex(3)}@example.com") }
      look_up(order.order_number, "riya@example.com")
      assert_response :too_many_requests
    end
  ensure
    Rack::Attack.reset!
    Rack::Attack.enabled = false
  end

  test "a guest's order emails link to the lookup page with the order number filled in" do
    order = place_guest_order
    helper = Object.new.extend(EmailHelper)

    assert_equal "#{Rails.configuration.client_url}/track-order?order=#{order.order_number}", helper.customer_order_url(order)
  end
end
