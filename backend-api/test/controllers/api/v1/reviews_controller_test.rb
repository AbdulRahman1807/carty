require "test_helper"

class Api::V1::ReviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @admin = users(:admin)
    @other_user = User.create!(
      email_address: "other_customer@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  # =========================================================================
  # 1. PUBLIC LISTING & AGGREGATES
  # =========================================================================

  test "GET /api/v1/products/:product_id/reviews is public and returns only approved reviews with aggregates" do
    # Approved review
    Review.create!(product: @product, user: @user, rating: 5, title: "Great shirt", body: "Loved it!", status: "approved")
    # Pending review (must be hidden)
    Review.create!(product: @product, user: @other_user, rating: 2, title: "Pending", body: "Waiting", status: "pending")

    get "/api/v1/products/#{@product.id}/reviews", as: :json

    assert_response :success
    body = response.parsed_body
    reviews = body["data"]["data"]
    meta = body["data"]["meta"]

    # Only 1 approved review returned
    assert_equal 1, reviews.length
    assert_equal "Great shirt", reviews.first["title"]
    assert_equal "approved", reviews.first["status"]

    # Meta contains aggregates
    aggregates = meta["rating_aggregates"]
    assert_equal 1, aggregates["reviews_count"]
    assert_equal 5.0, aggregates["average_rating"]
    assert_equal 1, aggregates["rating_distribution"]["5"]
    assert_equal 0, aggregates["rating_distribution"]["2"] # Pending review excluded from aggregates
  end

  # =========================================================================
  # 2. REVIEW CREATION & VERIFIED PURCHASE
  # =========================================================================

  test "POST /api/v1/products/:product_id/reviews requires authentication" do
    post "/api/v1/products/#{@product.id}/reviews",
         params: { review: { rating: 5, body: "Anonymous attempt" } },
         as: :json

    assert_response :unauthorized
  end

  test "POST creates review with pending status and derives is_verified_purchase: false when not purchased" do
    post "/api/v1/products/#{@product.id}/reviews",
         params: {
           review: {
             rating: 4,
             title: "Looks cool",
             body: "Haven't bought it yet, but design is nice",
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    body = response.parsed_body
    review_data = body["data"]

    assert_equal 4, review_data["rating"]
    assert_equal "pending", review_data["status"]
    assert_equal false, review_data["is_verified_purchase"]
  end

  test "POST derives is_verified_purchase: true when customer has a completed paid order" do
    # Create paid and confirmed order for this product
    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "confirmed",
      payment_status: "paid"
    )
    order.order_items.build(
      product: @product,
      product_variant: @variant,
      price: 29.99,
      quantity: 1,
      total: 29.99
    )
    order.save!

    post "/api/v1/products/#{@product.id}/reviews",
         params: {
           review: {
             rating: 5,
             title: "Verified Buyer Review",
             body: "Fits perfectly, high quality cotton.",
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    body = response.parsed_body
    review_data = body["data"]

    assert_equal 5, review_data["rating"]
    assert_equal "pending", review_data["status"]
    assert_equal true, review_data["is_verified_purchase"]
  end

  test "POST ignores client-submitted status and is_verified_purchase tampering" do
    post "/api/v1/products/#{@product.id}/reviews",
         params: {
           review: {
             rating: 5,
             title: "Hack attempt",
             body: "Trying to bypass moderation and verified status",
             status: "approved",             # Spoofed status
             is_verified_purchase: true,      # Spoofed verified purchase
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    body = response.parsed_body
    review_data = body["data"]

    # Server enforced status to pending and is_verified_purchase to false
    assert_equal "pending", review_data["status"]
    assert_equal false, review_data["is_verified_purchase"]
  end

  test "POST prevents duplicate reviews for the same product by the same customer" do
    Review.create!(product: @product, user: @user, rating: 5, body: "First review")

    post "/api/v1/products/#{@product.id}/reviews",
         params: {
           review: {
             rating: 3,
             body: "Duplicate review attempt",
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "You have already reviewed this product"
  end

  test "POST rejects cross-organization review attempt" do
    other_org = Organization.create!(name: "Other Org", slug: "other-org", is_active: true)
    other_cat = Category.create!(name: "Other Cat", organization: other_org)
    other_product = Product.new(name: "Foreign Item", organization: other_org, category: other_cat, status: "active")
    other_product.variants.build(name: "Standard", price: 10.0, stock: 5, sku: "FOR-1")
    other_product.save!

    post "/api/v1/products/#{other_product.id}/reviews",
         params: { review: { rating: 5, body: "Attempting review in another store" } },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :forbidden
  end

  # =========================================================================
  # 3. MY REVIEW ENDPOINT
  # =========================================================================

  test "GET /api/v1/products/:product_id/reviews/my_review retrieves customer's own review" do
    review = Review.create!(product: @product, user: @user, rating: 4, title: "My pending review", body: "In queue", status: "pending")

    get "/api/v1/products/#{@product.id}/reviews/my_review",
        headers: auth_headers_for(@user),
        as: :json

    assert_response :success
    body = response.parsed_body
    assert_equal review.id, body["data"]["id"]
    assert_equal "pending", body["data"]["status"]
  end

  test "GET /my_review returns 404 if customer has not reviewed the product" do
    get "/api/v1/products/#{@product.id}/reviews/my_review",
        headers: auth_headers_for(@user),
        as: :json

    assert_response :not_found
  end

  # =========================================================================
  # 4. REVIEW EDIT & PERMISSION CHECKS
  # =========================================================================

  test "PATCH /api/v1/products/:product_id/reviews/:id allows author to edit and resets status to pending" do
    review = Review.create!(product: @product, user: @user, rating: 4, body: "Initial body", status: "approved")

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}",
          params: {
            review: {
              rating: 5,
              body: "Updated body",
            },
          },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :success
    assert_equal 5, review.reload.rating
    assert_equal "Updated body", review.body
    # Must reset to pending moderation
    assert_equal "pending", review.status
  end

  test "PATCH prevents other customers from modifying someone else's review" do
    review = Review.create!(product: @product, user: @user, rating: 4, body: "Original body")

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}",
          params: { review: { rating: 1, body: "Vandalism attempt" } },
          headers: auth_headers_for(@other_user),
          as: :json

    assert_response :forbidden
    assert_equal 4, review.reload.rating
  end

  # =========================================================================
  # 5. REVIEW DELETION & AGGREGATE RECALCULATION
  # =========================================================================

  test "DELETE allows author to delete own review and updates product aggregates" do
    review = Review.create!(product: @product, user: @user, rating: 5, body: "Will be deleted", status: "approved")
    assert_equal 1, @product.reload.reviews_count

    delete "/api/v1/products/#{@product.id}/reviews/#{review.id}",
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert_equal 0, Review.where(id: review.id).count
    assert_equal 0, @product.reload.reviews_count
    assert_equal 0.0, @product.average_rating.to_f
  end

  test "DELETE prevents other customers from deleting someone else's review" do
    review = Review.create!(product: @product, user: @user, rating: 5, body: "Protected review")

    delete "/api/v1/products/#{@product.id}/reviews/#{review.id}",
           headers: auth_headers_for(@other_user),
           as: :json

    assert_response :forbidden
    assert Review.exists?(review.id)
  end

  # =========================================================================
  # 6. ADMIN MODERATION & WORKFLOW
  # =========================================================================

  test "PATCH /api/v1/reviews/:id/moderate allows admin to approve or reject reviews" do
    review = Review.create!(product: @product, user: @user, rating: 5, body: "Needs review", status: "pending")

    # Approve
    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "approved", moderation_note: "Verified content" },
          headers: auth_headers_for(@admin),
          as: :json

    assert_response :success
    assert_equal "approved", review.reload.status
    assert_equal @admin.id, review.moderated_by_id
    assert_equal 1, @product.reload.reviews_count

    # Reject
    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "rejected", moderation_note: "Violates policy" },
          headers: auth_headers_for(@admin),
          as: :json

    assert_response :success
    assert_equal "rejected", review.reload.status
    assert_equal 0, @product.reload.reviews_count
  end

  test "PATCH /api/v1/reviews/:id/moderate forbids non-admin customers" do
    review = Review.create!(product: @product, user: @user, rating: 5, body: "Customer attempt", status: "pending")

    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "approved" },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :forbidden
    assert_equal "pending", review.reload.status
  end

  test "GET /api/v1/reviews allows admin to list and filter reviews" do
    Review.create!(product: @product, user: @user, rating: 5, body: "Rev 1", status: "pending")
    Review.create!(product: @product, user: @other_user, rating: 4, body: "Rev 2", status: "approved")

    # Filter pending
    get "/api/v1/reviews", params: { status: "pending" }, headers: auth_headers_for(@admin)
    assert_response :success
    body = response.parsed_body
    assert_equal 1, body["data"]["data"].length
    assert_equal "pending", body["data"]["data"].first["status"]

    # Non-admin forbidden
    get "/api/v1/reviews", headers: auth_headers_for(@user)
    assert_response :forbidden
  end

  # =========================================================================
  # 6. AUTHORIZATION BOUNDARIES & PII LEAKAGE DEFENSE
  # =========================================================================

  test "public review listing NEVER exposes author email address" do
    Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      title: "Public Review",
      body: "Great shirt",
      status: "approved"
    )

    get "/api/v1/products/#{@product.id}/reviews", as: :json
    assert_response :success

    raw_json = response.body
    assert_not_includes raw_json, @user.email_address
    assert_not_includes raw_json, "email_address"
    assert_includes raw_json, "customer_name"
  end

  test "customer self-review endpoint NEVER exposes author email address" do
    Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      title: "My Review",
      body: "Private check",
      status: "pending"
    )

    get "/api/v1/products/#{@product.id}/reviews/my_review",
        headers: auth_headers_for(@user)
    assert_response :success

    raw_json = response.body
    assert_not_includes raw_json, @user.email_address
    assert_not_includes raw_json, "email_address"
  end

  test "review creation and update responses NEVER expose author email address" do
    # Create
    post "/api/v1/products/#{@product.id}/reviews",
         params: { review: { rating: 5, body: "New review body here" } },
         headers: auth_headers_for(@user),
         as: :json
    assert_response :created
    assert_not_includes response.body, @user.email_address
    assert_not_includes response.body, "email_address"

    review_id = response.parsed_body["data"]["id"]

    # Update
    patch "/api/v1/products/#{@product.id}/reviews/#{review_id}",
          params: { review: { body: "Updated review body here" } },
          headers: auth_headers_for(@user),
          as: :json
    assert_response :success
    assert_not_includes response.body, @user.email_address
    assert_not_includes response.body, "email_address"
  end

  test "admin moderation response includes customer email only for authorized administrators" do
    review = Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      body: "To moderate",
      status: "pending"
    )

    # Admin accesses moderation: user email is present for store administration
    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "approved" },
          headers: auth_headers_for(@admin),
          as: :json
    assert_response :success
    assert_includes response.body, @user.email_address

    # Non-admin attempt: strictly forbidden, no data exposed
    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "rejected" },
          headers: auth_headers_for(@user),
          as: :json
    assert_response :forbidden
    assert_not_includes response.body, @user.email_address
  end
end
