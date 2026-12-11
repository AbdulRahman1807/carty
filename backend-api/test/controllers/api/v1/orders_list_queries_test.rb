require "test_helper"

# The order list (admin Orders page, Dashboard, a customer's My Orders) must cost the same number
# of queries however many orders a page holds: one query per order or per line would make a page
# of 100 orders run thousands.
class OrdersListQueriesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TestImages

  setup do
    @org = organizations(:default)
    @org.update!(business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
    @tag = "LISTQ#{SecureRandom.hex(3).upcase}"
  end

  # An order with everything the list could load per order: its own product (category, variant,
  # attribute, uploaded image), a payment with a refund and its credit note, a delivery event and
  # a return with an item, still inside its return window.
  def rich_order(owner)
    order = paid_order(owner, probe_product)
    order.reload.update_columns(status: "delivered", delivered_at: 1.day.ago)
    order.record_fulfillment_event!(event_type: "delivered", from_status: "shipped", to_status: "delivered", actor: :system)
    order_return = OrderReturn.create!(order: order, user: owner, organization: @org, reason: "Too small", status: "requested",
                                       requested_at: Time.current)
    order_return.order_return_items.create!(order_item: order.order_items.sole, quantity: 1)
    order
  end

  def probe_product
    category = Category.create!(name: "List probe #{SecureRandom.hex(3)}", organization: @org)
    category.image.attach(ImageUpload.normalize(generated_image_upload(40, 40)))
    product = Product.create!(organization: @org, name: "List probe #{SecureRandom.hex(3)}", status: "active", category: category,
                              variants_attributes: [{ name: "M", sku: "LISTQ-#{SecureRandom.hex(4)}", price: 500, stock: 10 }])
    product.product_attributes.create!(key: "Fabric", value: "Cotton")
    product.images.attach(ImageUpload.normalize(generated_image_upload(40, 40)))
    perform_enqueued_jobs(only: ImageVariantsJob) # the image versions exist, as they do in a running store
    product
  end

  # Paid, then ₹10 refunded (a refund operation and a credit note).
  def paid_order(owner, product)
    order = Order.create!(user: owner, organization: @org, order_number: "#{@tag}-#{SecureRandom.hex(3)}",
                          shipping_address: { full_name: owner.name, email: owner.email_address, state: "Karnataka", city: "Bengaluru",
                                               zip_code: "560001", country: "IN", }.to_json)
    variant = product.variants.sole
    order.order_items.create!(product_id: product.id, product_variant_id: variant.id, product_name: product.name, price: variant.price,
                              quantity: 2, gst_rate: 0.18)
    payment = order.reload.payments.create!(provider: "razorpay", payment_reference: "order_lq_#{SecureRandom.hex(4)}", amount: order.total,
                                            currency: "INR", status: "pending")
    order.with_lock { payment.with_lock { PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: "pay_#{payment.id}") } }
    refund = RefundService.process_refund(payment: payment.reload, amount: 10, reason: "Goodwill", actor: users(:admin),
                                          idempotency_key: "lq-#{SecureRandom.hex(6)}")
    assert refund[:success], refund[:error]
    order
  end

  # An order still waiting for its payment, with the payment started (it reads its payments).
  def unpaid_order(owner)
    order = Order.create!(user: owner, organization: @org, order_number: "#{@tag}-#{SecureRandom.hex(3)}",
                          shipping_address: { full_name: owner.name, email: owner.email_address }.to_json)
    order.order_items.create!(product_id: products(:tshirt).id, product_variant_id: product_variants(:tshirt_medium).id,
                              product_name: "Classic Tee", price: 500, quantity: 1, gst_rate: 0.18)
    order.payments.create!(provider: "razorpay", payment_reference: "order_lq_#{SecureRandom.hex(4)}", amount: 500, currency: "INR",
                           status: "pending")
    order
  end

  # A customer of their own, so that nothing repeated per order is hidden by the query cache.
  def new_customer
    User.create!(email_address: "list_q_#{SecureRandom.hex(4)}@example.com", password: "password123", name: "List Customer",
                 role: "customer", organization: @org)
  end

  def list(headers, mine: false)
    count = 0
    counter = lambda do |*, payload|
      count += 1 unless payload[:cached] || payload[:name].in?(%w[SCHEMA TRANSACTION])
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
      get "/api/v1/orders", params: { search: @tag, per_page: 50, mine: mine.presence }.compact, headers: headers
    end
    assert_response :success
    [count, response.parsed_body.dig("data", "data")]
  end

  # Each round adds a delivered order with everything on it and an order awaiting payment.
  def assert_same_queries_for_more_orders(viewer, owner: -> { viewer }, mine: false)
    headers = auth_headers_for(viewer)
    add_orders = -> { [rich_order(owner.call), unpaid_order(owner.call)] }
    add_orders.call
    one, rows = list(headers, mine: mine)
    assert_equal 2, rows.size

    2.times { add_orders.call }
    three, rows = list(headers, mine: mine)
    assert_equal 6, rows.size
    assert_equal one, three, "two orders took #{one} queries, six took #{three}"
  end

  test "the store team's order list costs the same queries for six orders as for two" do
    assert_same_queries_for_more_orders(users(:staff), owner: -> { new_customer })
  end

  test "a customer's My Orders costs the same queries for six orders as for two" do
    assert_same_queries_for_more_orders(users(:customer), mine: true)
  end

  test "a team member's own My Orders costs the same queries for six orders as for two" do
    assert_same_queries_for_more_orders(users(:staff), mine: true)
  end

  # The admin list shows one line per order; the order itself (GET /orders/:id) has the rest.
  test "the store team's list rows carry what the list shows, not each order's whole history" do
    order = rich_order(users(:customer))
    _, rows = list(auth_headers_for(users(:staff)))
    row = rows.sole

    assert_equal [order.id, order.order_number, "delivered", "partially_refunded"], row.values_at("id", "order_number", "status", "payment_status")
    assert_equal order.total.to_s, row["total"].to_s
    assert_equal users(:customer).email_address, row.dig("user", "email_address")
    assert_equal users(:customer).name, row.dig("shipping_address", "full_name")
    %w[order_items payments refund_operations order_fulfillment_events order_returns credit_notes].each do |heavy|
      assert_not row.key?(heavy), "the list row carries #{heavy}"
    end

    get "/api/v1/orders/#{order.id}", headers: auth_headers_for(users(:staff))
    assert_response :success
    detail = response.parsed_body["data"]
    assert_equal 1, detail["payments"].size
    assert_equal 1, detail["order_returns"].sole["return_items"].size
  end

  test "a team member's own My Orders shows their orders as a customer sees them" do
    rich_order(users(:staff))
    _, rows = list(auth_headers_for(users(:staff)), mine: true)
    row = rows.sole

    assert_equal 1, row["order_items"].size
    assert_equal 1, row["order_items"].sole.dig("product", "images").size
    # The line's picture and link, not the product's whole catalogue record.
    assert_equal %w[id images name slug], row["order_items"].sole["product"].keys.sort
    assert row.dig("return_options", "eligible")
    assert_equal 1, row["order_returns"].sole["return_items"].size
    assert_equal 1, row["credit_notes"].size
    assert_not row.key?("payments")
  end
end
