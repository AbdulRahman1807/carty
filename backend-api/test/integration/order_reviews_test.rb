# frozen_string_literal: true

require "test_helper"

# Reviewing what an order delivered, from the review request email's link: no sign-in, so guests
# can review. A guest's review belongs to the order, an account's to the account.
class OrderReviewsTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers
  include DeliveredOrders

  setup do
    @store = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @admin = users(:admin)
  end

  def show(order)
    get "/api/v1/order_reviews/#{CGI.escape(review_link_token(order))}"
  end

  def write(order, rating: 5, body: "Fits well and feels great.", product: @product, title: "Great tee")
    post "/api/v1/order_reviews/#{CGI.escape(review_link_token(order))}/reviews",
         params: { product_id: product.id, review: { rating: rating, title: title, body: body } }, as: :json
  end

  test "a guest reviews through the link: it belongs to the order, shows as first name and initial, and waits for approval" do
    order = delivered_order

    show(order)
    assert_response :success
    data = response.parsed_body["data"]
    assert_equal [order.order_number, "Carty"], data.values_at("order_number", "store_name")
    item = data["items"].sole
    assert_equal [@product.id, true, nil, nil], item.values_at("product_id", "can_review", "reason", "review")

    write(order)
    assert_response :created
    review = Review.sole
    assert_equal [nil, order.id, "pending", true], [review.user_id, review.order_id, review.status, review.is_verified_purchase]
    assert_not_includes response.body, "riya@example.com"

    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "approved" }, headers: auth_headers_for(@admin), as: :json
    get "/api/v1/products/#{@product.id}/reviews"
    published = response.parsed_body.dig("data", "data").sole
    assert_equal ["Riya S.", "Great tee"], published.values_at("customer_name", "title")
    assert_not_includes response.body, "riya@example.com"

    get "/api/v1/reviews", headers: auth_headers_for(@admin)
    admin_view = response.parsed_body.dig("data", "data").sole
    assert_equal ["Riya Kumari Sen", "riya@example.com"], admin_view.values_at("author_name", "author_email"), "the team sees who it was"
  end

  test "the guest can see their review, edit it, and withdraw it through the same link" do
    order = delivered_order
    write(order)
    review = Review.sole
    review.update_columns(status: "approved")

    show(order)
    assert_equal review.id, response.parsed_body.dig("data", "items", 0, "review", "id")
    assert_equal [false, "already_reviewed"], response.parsed_body.dig("data", "items", 0).values_at("can_review", "reason")

    patch "/api/v1/order_reviews/#{CGI.escape(review_link_token(order))}/reviews/#{review.id}",
          params: { review: { rating: 4, body: "Fixed a typo" } }, as: :json
    assert_response :success
    assert_equal ["pending", 4], review.reload.values_at(:status, :rating)
    assert_not_nil review.edited_at

    delete "/api/v1/order_reviews/#{CGI.escape(review_link_token(order))}/reviews/#{review.id}"
    assert_response :success
    assert_equal 0, Review.count
  end

  test "a guest can't review the same product twice, or by ordering it again with the same email" do
    first = delivered_order
    write(first)
    assert_response :created

    write(first)
    assert_response :unprocessable_entity
    assert_equal "You have already reviewed this product.", response.parsed_body["error"]

    again = delivered_order(email: "RIYA@example.com ")
    write(again)
    assert_response :unprocessable_entity

    someone_else = delivered_order(email: "asha@example.com")
    write(someone_else)
    assert_response :created, "a different guest can review it too"
    assert_equal 2, Review.where(user_id: nil).count
  end

  test "an account's order review is the account's own, so the product page shows it as theirs" do
    customer = users(:customer)
    order = delivered_order(user: customer, email: customer.email_address)

    write(order)

    assert_response :created
    review = Review.sole
    assert_equal [customer.id, order.id], [review.user_id, review.order_id]
    get "/api/v1/products/#{@product.id}/reviews/eligibility", headers: auth_headers_for(customer)
    assert_equal [false, "already_reviewed"], response.parsed_body["data"].values_at("can_review", "reason")
  end

  test "the store's team can't use the link to review its products" do
    order = delivered_order(user: users(:staff), email: "staff@example.com")

    write(order)

    assert_response :forbidden
    assert_equal "Store team accounts can't review the store's own products.", response.parsed_body["error"]
    assert_equal 0, Review.count
  end

  test "an order that hasn't been delivered, or a product that isn't in it, can't be reviewed" do
    shipped = delivered_order(status: "shipped")
    shipped.update_columns(delivered_at: nil)
    write(shipped)
    assert_response :forbidden
    assert_equal "This order hasn't been delivered yet. You can review it once it has.", response.parsed_body["error"]

    other = Product.create!(org_id: @store.id, name: "Other Product", category: categories(:clothing), status: "active",
                            variants_attributes: [{ name: "One", sku: "OTHER-1", price: 10, stock: 5 }])
    write(delivered_order, product: other)
    assert_response :not_found
  end

  test "a link that is wrong, expired, or from an erased order opens nothing" do
    order = delivered_order

    get "/api/v1/order_reviews/not-a-real-token"
    assert_response :not_found
    assert_includes response.parsed_body["error"], "isn't valid, or it has expired"

    token = review_link_token(order)
    travel Order::REVIEW_REQUEST_TTL + 1.day do
      get "/api/v1/order_reviews/#{CGI.escape(token)}"
      assert_response :not_found
    end

    order.update_columns(shipping_address: Order.anonymize_address_snapshot(order.shipping_address))
    get "/api/v1/order_reviews/#{CGI.escape(token)}"
    assert_response :not_found, "erasing the order's personal data revokes the link"
  end

  test "the link reviews an order's products but doesn't open the order" do
    order = delivered_order

    get "/api/v1/orders/#{order.order_number}", headers: { "X-Guest-Order-Token" => review_link_token(order) }

    assert_response :unauthorized
  end

  test "erasing an order's personal data removes its guest reviews" do
    order = delivered_order
    write(order)
    assert_equal 1, Review.count

    order.anonymize_customer_pii!

    assert_equal 0, Review.count
  end

  test "a link only works in the store its order belongs to" do
    other_store = Organization.create!(name: "Other Store", slug: "other-store-links")
    other_category = Category.create!(org_id: other_store.id, name: "Other Things")
    other_product = Product.create!(org_id: other_store.id, name: "Foreign Item", category: other_category, status: "active",
                                    variants_attributes: [{ name: "One", sku: "FOREIGN-1", price: 10, stock: 5 }])
    other_guest = User.create!(email_address: "guest-orders+other-store-links@example.local", password: "password123", role: "customer", organization: other_store)
    foreign = Order.new(org_id: other_store.id, user: other_guest, shipping_address: { email: "x@example.com" }.to_json, status: "delivered", payment_status: "paid")
    foreign.order_items.build(product: other_product, product_variant: other_product.variants.first, price: 10, quantity: 1, total: 10)
    foreign.save!
    foreign.update_columns(delivered_at: 8.days.ago)

    show(foreign)

    assert_response :not_found
  end

  test "the review link endpoints are rate limited by IP" do
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    freeze_time do
      30.times { get "/api/v1/order_reviews/not-a-real-token" }
      assert_response :not_found
      get "/api/v1/order_reviews/not-a-real-token"
      assert_response :too_many_requests
    end
  ensure
    Rack::Attack.reset!
    Rack::Attack.enabled = false
  end
end
