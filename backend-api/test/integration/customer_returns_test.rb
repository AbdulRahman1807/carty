require "test_helper"

# What the storefront needs for customers to request returns from their account, and for the
# store team to see what the customer wrote.
class CustomerReturnsTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
  end

  def delivered_order(quantity: 3, delivered_at: 2.days.ago)
    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid",
                          shipping_address: { full_name: "Asha", address: "1 MG Road", city: "Pune", state: "Maharashtra", zip_code: "411001" }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: @variant.product.name,
                              price: @variant.price, quantity: quantity, total: @variant.price * quantity)
    order.recalculate_totals
    order.update_columns(status: "delivered", payment_status: "paid", delivered_at: delivered_at)
    order.reload
  end

  def customer_order(order)
    get api_v1_order_url(order), headers: auth_headers_for(@customer), as: :json
    assert_response :success
    response.parsed_body["data"]
  end

  def request_return(order, items:, reason: "Doesn’t fit", notes: nil)
    post return_request_api_v1_order_url(order), headers: auth_headers_for(@customer),
                                                 params: { reason: reason, notes: notes, items: items }, as: :json
  end

  test "a delivered order inside its window tells the customer what can be returned and until when" do
    order = delivered_order(quantity: 3)

    options = customer_order(order)["return_options"]
    assert_equal true, options["eligible"]
    assert_equal [{ "order_item_id" => order.order_items.first.id, "returnable_quantity" => 3 }], options["items"]
    assert_in_delta (order.delivered_at + order.return_window).to_f, Time.zone.parse(options["deadline"]).to_f, 1
  end

  test "what can be returned is looked up in one query, not one per item" do
    order = delivered_order(quantity: 1)
    # Past checkout the order is locked against new lines, so the second one skips validation
    other = Product.new(name: "Second item", status: "active", org_id: @store.id, category: categories(:clothing))
    other.variants.build(name: "Second item M", sku: "RET-#{SecureRandom.hex(3)}", price: 100, stock: 5)
    other.save!
    order.order_items.new(product: other, product_variant: other.variants.first, product_name: other.name,
                          price: 100, quantity: 2, total: 200).save!(validate: false)
    order = Order.find(order.id)
    assert_equal 2, order.order_items.size

    queries = []
    counter = ->(*, payload) { queries << payload[:sql] if payload[:name] != "SCHEMA" && payload[:sql].include?("order_return_items") }
    options = ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { order.return_options }

    assert_equal 1, queries.size
    assert_equal [1, 2], options[:items].pluck(:returnable_quantity).sort
  end

  test "an order past its window, or not yet delivered, offers no return" do
    late = delivered_order(delivered_at: 30.days.ago)
    assert_equal false, customer_order(late)["return_options"]["eligible"]
    assert_empty customer_order(late)["return_options"]["items"]

    shipped = delivered_order
    shipped.update_columns(status: "shipped", delivered_at: nil)
    options = customer_order(shipped)["return_options"]
    assert_equal false, options["eligible"]
    assert_nil options["deadline"]
  end

  test "the customer's request keeps their note apart from the team's notes, and they see their requests" do
    order = delivered_order(quantity: 3)
    request_return(order, items: [{ order_item_id: order.order_items.first.id, quantity: 2 }], notes: "Runs a size small")
    assert_response :created

    ret = order.order_returns.last
    assert_equal "Doesn’t fit", ret.reason
    assert_equal "Runs a size small", ret.customer_note
    assert_nil ret.admin_notes

    patch approve_api_v1_order_return_url(ret), headers: auth_headers_for(users(:staff)), params: { notes: "Check stitching" }, as: :json
    assert_response :success
    assert_equal "Runs a size small", ret.reload.customer_note, "the team's note never replaces the customer's"
    assert_equal "Check stitching", ret.admin_notes

    data = customer_order(order)
    mine = data["order_returns"].sole
    assert_equal "approved", mine["status"]
    assert_equal "Runs a size small", mine["customer_note"]
    assert_equal [2], mine["return_items"].pluck("quantity")
    assert_not mine.key?("admin_notes"), "internal notes stay internal"
    assert_equal false, data["return_options"]["eligible"], "one return at a time while one is open"
  end

  test "after a partial return is completed, the rest of the order can still be returned" do
    order = delivered_order(quantity: 3)
    request_return(order, items: [{ order_item_id: order.order_items.first.id, quantity: 1 }])
    ret = order.order_returns.last
    staff = auth_headers_for(users(:staff))
    patch approve_api_v1_order_return_url(ret), headers: staff, as: :json
    perform_enqueued_jobs(only: ReturnRefundJob) do
      patch receive_api_v1_order_return_url(ret), headers: staff, params: { restock: true }, as: :json
    end
    assert_response :success

    options = customer_order(order)["return_options"]
    assert_equal "delivered", order.reload.status
    assert_equal true, options["eligible"]
    assert_equal [2], options["items"].pluck("returnable_quantity")
  end

  test "the store team sees the customer's note" do
    order = delivered_order
    request_return(order, items: [{ order_item_id: order.order_items.first.id, quantity: 1 }], notes: "Torn seam")

    get api_v1_order_url(order), headers: auth_headers_for(users(:staff)), as: :json
    assert_equal "Torn seam", response.parsed_body.dig("data", "order_returns", 0, "customer_note")
  end

  test "notes are limited to 1,000 characters" do
    order = delivered_order
    request_return(order, items: [{ order_item_id: order.order_items.first.id, quantity: 1 }], notes: "x" * 1001)

    assert_response :unprocessable_entity
    assert_empty order.order_returns
  end
end
