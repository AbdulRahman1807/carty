require "test_helper"

# The store team creates an order for a customer (a phone or WhatsApp order); the customer is
# emailed a link and pays online. Same rules as checkout: the server prices the order and
# reserves the stock; the team can't set prices, status or payment.
class StaffCreatedOrdersTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  ADDRESS = { "full_name" => "Asha Rao", "phone" => "9876500000", "address" => "1 MG Road", "city" => "Pune",
              "state" => "Maharashtra", "zip_code" => "411001", "country" => "IN", }.freeze

  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @staff = users(:staff)
    @variant = product_variants(:tshirt_medium) # ₹29.99, stock 50
    ShippingCalculator.reset_configuration!
  end

  def create_order(actor: @staff, **body)
    body = { customer_id: @customer.id, shipping_address: ADDRESS,
             items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 2 }], }.merge(body)
    post api_v1_admin_orders_url, params: body, headers: auth_headers_for(actor), as: :json
  end

  test "staff create an unpaid order for the customer, priced by the server, holding stock for three days" do
    freeze_time do
      create_order(items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 2, price: "0.01" }],
                   status: "delivered", payment_status: "paid", shipping_fee: 0, tax: 0)
      assert_response :created

      order = Order.find(response.parsed_body.dig("data", "id"))
      assert_enqueued_with(job: NotificationJob, args: ["order_payment_request", "Order", order.id, {}, ""])
      assert_equal @customer, order.user
      assert_equal %w[pending unpaid], [order.status, order.payment_status], "the team cannot mark an order paid or delivered"
      assert_equal BigDecimal("59.98"), order.subtotal, "catalogue prices, not the request's"
      assert_equal BigDecimal("50"), order.shipping_fee
      assert_equal 3.days.from_now, order.expires_at
      assert_equal 48, @variant.reload.stock
      assert_equal "Pune", JSON.parse(order.shipping_address)["city"]
      assert_match "has been emailed a link to pay", response.parsed_body["message"]

      event = ActivityEvent.find_by!(action: "order.created_for_customer", subject: order)
      assert_equal @staff, event.actor
      assert_equal order.order_number, event.metadata["order_number"]
    end
  end

  test "items that aren't a list of lines are refused, not a server error" do
    [["bad"], "bad", [], Array.new(Order::MAX_LINES + 1) { { product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 1 } }].each do |items|
      create_order(items: items)
      assert_response :unprocessable_entity, items.inspect.first(40)
    end
  end

  test "a saved address of the customer can be used, but not someone else's" do
    address = @customer.addresses.create!(full_name: "Asha Rao", phone_number: "9876500000", address_line_1: "2 FC Road",
                                          city: "Pune", state: "Maharashtra", postal_code: "411004", country: "IN")
    create_order(shipping_address: nil, address_id: address.id)
    assert_response :created
    assert_equal "2 FC Road", JSON.parse(Order.last.shipping_address)["address"]

    other = @staff.addresses.create!(full_name: "Staff", phone_number: "9876500001", address_line_1: "3 JM Road",
                                     city: "Pune", state: "Maharashtra", postal_code: "411005", country: "IN")
    assert_no_difference -> { Order.count } do
      create_order(shipping_address: nil, address_id: other.id)
    end
    assert_response :not_found
  end

  test "checkout's rules apply: a delivery address is required and the stock must be there" do
    assert_no_difference -> { Order.count } do
      create_order(shipping_address: ADDRESS.merge("zip_code" => ""))
    end
    assert_response :unprocessable_entity
    assert_match "Delivery address", response.parsed_body["error"]

    create_order(items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 51 }])
    assert_response :unprocessable_entity
    assert_equal 50, @variant.reload.stock
  end

  test "the total the team saw must still be the total" do
    create_order(expected_total: "1.00")
    assert_response :unprocessable_entity
    assert_match "Price update detected", response.parsed_body["error"]
  end

  test "a customer with too many unpaid orders gets no more until they pay or cancel one" do
    Order::MAX_OPEN_UNPAID_ORDERS_PER_USER.times { create_order; assert_response :created }
    create_order
    assert_response :too_many_requests
    assert_match "This customer has", response.parsed_body["error"]
  end

  test "only the store team can create orders, and only for the store's customers" do
    create_order(actor: @customer)
    assert_response :forbidden

    create_order(customer_id: @staff.id)
    assert_response :not_found
  end

  test "a draft store takes no orders" do
    @store.update_columns(status: "draft")
    post api_v1_admin_orders_url, params: { customer_id: @customer.id, shipping_address: ADDRESS,
                                            items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 1 }], },
                                  headers: { "Authorization" => auth_headers_for(@staff)["Authorization"] }, as: :json
    assert_response :unprocessable_entity
    assert_match "Publish the store", response.parsed_body["error"]
  end

  test "the email tells the customer what they owe, by when, and links to the order to pay" do
    create_order
    order = Order.last
    mail = CustomerMailer.order_payment_request(order)

    assert_equal [@customer.email_address], mail.to
    assert_match order.order_number, mail.subject
    body = mail.text_part.body.to_s
    assert_match Inr.format(order.total), body
    assert_match "/order-confirmation/#{order.order_number}", body
    assert_match order.expires_at.in_time_zone("Asia/Kolkata").strftime("%-d %B %Y"), body
    assert_match "1 MG Road", mail.html_part.body.to_s
  end

  test "the team can find a customer by name, email or phone and see their saved addresses" do
    get api_v1_users_url, params: { role: "customer", q: @customer.email_address.upcase }, headers: auth_headers_for(@staff)
    assert_equal [@customer.id], response.parsed_body.dig("data", "data").pluck("id")

    @customer.addresses.create!(full_name: "Asha Rao", phone_number: "9876500000", address_line_1: "2 FC Road",
                                city: "Pune", state: "Maharashtra", postal_code: "411004", country: "IN")
    get api_v1_admin_customer_addresses_url(@customer), headers: auth_headers_for(@staff)
    assert_response :success
    assert_equal ["2 FC Road"], response.parsed_body["data"].pluck("address_line_1")

    get api_v1_admin_customer_addresses_url(@customer), headers: auth_headers_for(@customer)
    assert_response :forbidden
  end
end
