require "test_helper"

# Requests that are malformed, repeated or aimed outside their bounds: each is refused with the
# API's own error, and changes nothing.
class RequestHardeningTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @owner = users(:admin)
    @staff = users(:staff)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
  end

  def delivered_order
    order = Order.create!(user: @customer, organization: @org, shipping_address: { email: @customer.email_address }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: 500, quantity: 2, total: 1000)
    order.update_columns(status: "delivered", delivered_at: 1.day.ago, payment_status: "paid", total: 1000, subtotal: 1000,
                         invoice_number: "HARD/#{SecureRandom.hex(3)}", invoiced_at: Time.current)
    order.payments.create!(provider: "razorpay", payment_reference: "order_hard_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_hard_#{SecureRandom.hex(4)}", amount: 1000, currency: "INR", status: "completed")
    order
  end

  test "an order preview takes a list of lines, and only so many" do
    [["1"], "1", Array.new(Order::MAX_LINES + 1) { { product_id: @variant.product_id, quantity: 1 } }].each do |items|
      post preview_api_v1_orders_url, params: { items: items }, as: :json
      assert_response :bad_request, "items: #{items.to_s.truncate(60)}"
    end
  end

  test "a return that lists the same line twice is refused" do
    order = delivered_order
    line = { order_item_id: order.order_items.first.id, quantity: 2 }

    error = assert_raises(OrderReturnService::ReturnError) do
      OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small", items_payload: [line, line])
    end
    assert_match(/more than once/, error.message)
    assert_equal 0, order.order_returns.count
  end

  test "a return is received only with a refund the payment can cover, and stock is untouched otherwise" do
    order = delivered_order
    order_return = OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @owner)
    stock = @variant.reload.stock

    ["-1", "abc", "1001"].each do |amount|
      patch receive_api_v1_order_return_url(order_return), params: { refund_amount: amount }, headers: auth_headers_for(@owner), as: :json
      assert_response :unprocessable_entity, "refund_amount: #{amount}"
    end
    assert_equal "approved", order_return.reload.status
    assert_equal stock, @variant.reload.stock
  end

  test "a customer can't act on returns, or learn which ids exist" do
    patch approve_api_v1_order_return_url(0), headers: auth_headers_for(@customer), as: :json
    assert_response :forbidden
  end

  test "settings links can't point at another site, and a footer must be an object" do
    [
      { navigation: [{ label: "Away", path: "//evil.example" }] },
      { footer: { quick_links: [{ label: "Away", path: "/\\evil.example" }] } },
    ].each do |config|
      patch "/api/v1/admin/storefront/config", params: { storefront_config: config }, headers: auth_headers_for(@owner), as: :json
      assert_response :unprocessable_entity, config.to_json
    end

    @org.storefront_config = { "footer" => "x" }
    assert_not @org.valid?
  end

  test "a saved contact detail is cleared by sending null" do
    patch "/api/v1/admin/storefront/config", params: { storefront_config: { contact: { phone: "+91 98765 43210" } } },
                                             headers: auth_headers_for(@owner), as: :json
    assert_response :success

    patch "/api/v1/admin/storefront/config", params: { storefront_config: { contact: { phone: nil } } },
                                             headers: auth_headers_for(@owner), as: :json
    assert_response :success
    assert_nil @org.reload.storefront_config.dig("contact", "phone")
  end

  test "a banner order that repeats an id is refused" do
    first, second = Array.new(2) do |i|
      Banner.new(organization: @org, title: "B#{i}", position: i).tap { |banner| banner.save!(validate: false) }
    end

    put reorder_api_v1_admin_banners_url, params: { ids: [first.id, first.id, second.id] }, headers: auth_headers_for(@owner), as: :json

    assert_response :unprocessable_entity
  end

  test "shoppers don't see categories that are switched off" do
    hidden = Category.create!(organization: @org, name: "Not on sale yet", is_active: false)

    get api_v1_categories_url, as: :json
    assert_not_includes response.body, "Not on sale yet"
    get api_v1_category_url(hidden.slug), as: :json
    assert_response :not_found

    get api_v1_category_url(hidden.id), headers: auth_headers_for(@staff), as: :json
    assert_response :success
  end

  test "a draft store's categories are for its team" do
    @org.update!(status: "draft")

    get api_v1_categories_url, as: :json
    assert_response :forbidden
  end

  test "the review list asks a signed-out visitor to sign in" do
    get api_v1_reviews_url, as: :json
    assert_response :unauthorized
  end
end
