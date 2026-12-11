require "test_helper"

# One customer can't read or change another customer's things. Each refusal is paired with the
# owner making the same request and succeeding, so a wrong path can't pass as a refusal.
class CustomerDataIsolationTest < ActionDispatch::IntegrationTest
  include DeliveredOrders

  setup do
    @store = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @customer = users(:customer)
    @other = User.create!(name: "Other Customer", email_address: "other-#{SecureRandom.hex(4)}@example.com", password: "password123",
                          role: "customer", organization: @store)
  end

  def as(user)
    auth_headers_for(user)
  end

  def returned_order
    order = delivered_order(user: @customer, delivered: 1.day.ago)
    [order, OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")]
  end

  # A return is shown with its order (GET /orders/:id), so it follows the order's access.
  test "a return is shown to its customer only" do
    order, order_return = returned_order

    get api_v1_order_url(order), headers: as(@other), as: :json
    assert_not response.successful?, "another customer got #{response.status}"
    assert_not_includes response.body, order_return.reason

    get api_v1_order_url(order), headers: as(@customer), as: :json
    assert_response :success
    assert_equal [order_return.id], response.parsed_body.dig("data", "order_returns").pluck("id")
  end

  test "a customer's order list has only their own orders" do
    order = delivered_order(user: @customer)

    get api_v1_orders_url, headers: as(@other), as: :json
    assert_response :success
    assert_not_includes response.parsed_body.dig("data", "data").pluck("id"), order.id

    get api_v1_orders_url, headers: as(@customer), as: :json
    assert_includes response.parsed_body.dig("data", "data").pluck("id"), order.id
  end

  test "a customer can't see another customer's account" do
    get api_v1_user_url(@customer), headers: as(@other), as: :json
    assert_response :forbidden

    get api_v1_user_url(@customer), headers: as(@customer), as: :json
    assert_response :success
    assert_equal @customer.email_address, response.parsed_body.dig("data", "email_address")
  end

  test "an order's fulfillment log is for the store team, not even its customer" do
    order = delivered_order(user: @customer)
    assert order.order_fulfillment_events.exists?

    get api_v1_order_url(order), headers: as(@customer), as: :json
    assert_response :success
    assert_not response.parsed_body["data"].key?("order_fulfillment_events")

    get api_v1_order_url(order), headers: as(users(:staff)), as: :json
    assert_response :success
    assert_not_empty response.parsed_body.dig("data", "order_fulfillment_events")
  end

  test "deleting someone else's stock alert leaves it open" do
    sold_out = @product.variants.create!(name: "Sold out", sku: "TEE-SO-#{SecureRandom.hex(3)}", price: 29.99, stock: 0)
    alert = @customer.stock_alerts.create!(product: @product, product_variant: sold_out)

    delete api_v1_stock_alert_url(alert), headers: as(@other), as: :json
    assert @customer.stock_alerts.open.exists?(alert.id)

    delete api_v1_stock_alert_url(alert), headers: as(@customer), as: :json
    assert_not @customer.stock_alerts.open.exists?(alert.id)
  end

  test "removing a product from your wishlist leaves other customers' wishlists alone" do
    @customer.wishlist_items.create!(product: @product)
    @other.wishlist_items.create!(product: @product)

    delete "/api/v1/wishlist/#{@product.id}", headers: as(@other)

    assert_response :success
    assert_not @other.wishlist_items.exists?(product: @product)
    assert @customer.wishlist_items.exists?(product: @product)
  end

  test "a review link edits or withdraws only its own order's reviews" do
    reviews = [delivered_order(email: "first@example.com"), delivered_order(email: "second@example.com")].map do |order|
      post "/api/v1/order_reviews/#{CGI.escape(review_link_token(order))}/reviews",
           params: { product_id: @product.id, review: { rating: 5, title: "Great", body: "Fits well and feels great." } }, as: :json
      assert_response :created
      [order, Review.find(response.parsed_body.dig("data", "id"))]
    end
    (first_order, _first_review), (second_order, second_review) = reviews
    first_link = "/api/v1/order_reviews/#{CGI.escape(review_link_token(first_order))}/reviews/#{second_review.id}"

    patch first_link, params: { review: { rating: 1 } }, as: :json
    assert_response :not_found
    delete first_link
    assert_response :not_found
    assert_equal 5, second_review.reload.rating

    patch "/api/v1/order_reviews/#{CGI.escape(review_link_token(second_order))}/reviews/#{second_review.id}",
          params: { review: { rating: 4 } }, as: :json
    assert_response :success
    assert_equal 4, second_review.reload.rating
  end

  test "a password is reset only with a valid reset token" do
    put "/api/v1/passwords/not-a-token", params: { password: "newpassword123", password_confirmation: "newpassword123" }, as: :json
    assert_response :unprocessable_entity
    assert @customer.reload.authenticate("password123")

    put "/api/v1/passwords/#{@customer.generate_token_for(:password_reset)}",
        params: { password: "newpassword123", password_confirmation: "newpassword123" }, as: :json
    assert_response :success
    assert @customer.reload.authenticate("newpassword123")
  end
end
