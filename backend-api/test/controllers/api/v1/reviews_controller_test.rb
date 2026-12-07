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

  # The customer has received the product: the only way to be allowed to review it.
  def receive_product!(user, product: @product, variant: @variant)
    order = Order.new(org_id: @org.id, user: user, shipping_address: "{}", status: "delivered", payment_status: "paid")
    order.order_items.build(product: product, product_variant: variant, price: 29.99, quantity: 1, total: 29.99)
    order.save!
    order.update_columns(delivered_at: 1.day.ago)
    order
  end

  test "the store team can delete a product that has reviews, and the reviews go with it" do
    product = Product.new(name: "Delete me", status: "active", org_id: @org.id, category: categories(:clothing))
    product.variants.build(name: "Delete me M", sku: "DEL-#{SecureRandom.hex(3)}", price: 100, stock: 1)
    product.save!
    Review.create!(product: product, user: @user, rating: 4, body: "Fine", status: "approved")

    assert_difference -> { Review.count }, -1 do
      delete "/api/v1/products/#{product.id}", headers: auth_headers_for(@admin), as: :json
    end

    assert_response :success
    assert_not Product.exists?(product.id)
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

  test "POST is refused for a customer who hasn't received the product" do
    post "/api/v1/products/#{@product.id}/reviews",
         params: { review: { rating: 4, title: "Looks cool", body: "Haven't bought it yet, but design is nice" } },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :forbidden
    assert_equal "Only customers who have received this product can review it.", response.parsed_body["error"]
    assert_equal 0, @product.reviews.count
  end

  test "POST from a customer who received the product creates a pending, verified review" do
    receive_product!(@user)

    post "/api/v1/products/#{@product.id}/reviews",
         params: { review: { rating: 5, title: "Verified Buyer Review", body: "Fits perfectly, high quality cotton." } },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    data = response.parsed_body["data"]
    assert_equal [5, "pending", true], data.values_at("rating", "status", "is_verified_purchase")
    assert_equal 0, @product.reload.reviews_count, "it waits for approval before counting"
  end

  test "POST ignores client-submitted status and moderation fields" do
    receive_product!(@user)
    post "/api/v1/products/#{@product.id}/reviews",
         params: {
           review: {
             rating: 5,
             title: "Hack attempt",
             body: "Trying to bypass moderation and verified status",
             status: "approved",             # Spoofed status
             rejection_reason: "abusive",     # Spoofed moderation field
             edited_at: 1.year.ago,           # Spoofed edit marker
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    body = response.parsed_body
    review_data = body["data"]

    assert_equal "pending", review_data["status"]
    assert_nil review_data["rejection_reason"]
    assert_nil review_data["edited_at"]
  end

  test "POST prevents duplicate reviews for the same product by the same customer" do
    receive_product!(@user)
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

    # Reject, with the rule it breaks
    patch "/api/v1/reviews/#{review.id}/moderate",
          params: { status: "rejected", rejection_reason: "off_topic", moderation_note: "About delivery, not the product" },
          headers: auth_headers_for(@admin),
          as: :json

    assert_response :success
    assert_equal ["rejected", "off_topic"], review.reload.values_at(:status, :rejection_reason)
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
    receive_product!(@user)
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

  # =========================================================================
  # 7. BUYERS ONLY, MODERATION RULES, TRANSPARENCY
  # =========================================================================

  test "the store's own team and guest checkout accounts can't review" do
    receive_product!(users(:staff))
    guest = User.create!(email_address: "guest-orders+default@example.local", password: "password123", role: "customer", organization: @org)
    receive_product!(guest)

    [[users(:staff), "Store team accounts can't review the store's own products."],
     [@admin, "Store team accounts can't review the store's own products."],
     [guest, "Sign in with your account to review this product."],].each do |user, message|
      post "/api/v1/products/#{@product.id}/reviews", params: { review: { rating: 5, body: "Great" } }, headers: auth_headers_for(user), as: :json
      assert_response :forbidden
      assert_equal message, response.parsed_body["error"]
    end
  end

  test "eligibility tells the review form who can review, and shows their own review" do
    get "/api/v1/products/#{@product.id}/reviews/eligibility"
    assert_response :success
    assert_equal [false, "not_signed_in", nil], response.parsed_body["data"].values_at("can_review", "reason", "review")

    get "/api/v1/products/#{@product.id}/reviews/eligibility", headers: auth_headers_for(@user)
    assert_equal [false, "not_purchased"], response.parsed_body["data"].values_at("can_review", "reason")
    assert_equal "Only customers who have received this product can review it.", response.parsed_body.dig("data", "message")

    receive_product!(@user)
    get "/api/v1/products/#{@product.id}/reviews/eligibility", headers: auth_headers_for(@user)
    assert_equal [true, nil], response.parsed_body["data"].values_at("can_review", "reason")

    Review.create!(product: @product, user: @user, rating: 4, body: "Good", status: "rejected", rejection_reason: "off_topic")
    get "/api/v1/products/#{@product.id}/reviews/eligibility", headers: auth_headers_for(@user)
    data = response.parsed_body["data"]
    assert_equal [false, "already_reviewed"], data.values_at("can_review", "reason")
    assert_equal ["rejected", "off_topic"], data["review"].values_at("status", "rejection_reason")
    assert_not_includes response.body, @user.email_address
  end

  test "a review shows its author as first name and last initial, with its date" do
    @user.update!(name: "Riya Kumari Sen")
    @other_user.update!(name: "Asha")
    Review.create!(product: @product, user: @user, rating: 5, body: "Great", status: "approved")
    Review.create!(product: @product, user: @other_user, rating: 4, body: "Good", status: "approved")

    get "/api/v1/products/#{@product.id}/reviews"

    reviews = response.parsed_body.dig("data", "data")
    assert_equal ["Asha", "Riya S."], reviews.pluck("customer_name").sort
    assert(reviews.all? { |review| review["created_at"].present? })
  end

  test "editing a review marks it edited and sends it back for approval; an unchanged save doesn't" do
    review = Review.create!(product: @product, user: @user, rating: 4, body: "Initial body", status: "approved")

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}", params: { review: { rating: 4, body: "Initial body" } }, headers: auth_headers_for(@user), as: :json
    assert_nil review.reload.edited_at

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}", params: { review: { rating: 4, body: "Fixed a typo" } }, headers: auth_headers_for(@user), as: :json
    assert_response :success
    assert_not_nil review.reload.edited_at
    assert_equal "pending", review.status
  end

  test "a customer can fix a rejected review and send it back" do
    review = Review.create!(product: @product, user: @user, rating: 2, body: "Call me on 98765 43210", status: "rejected", rejection_reason: "personal_information")

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}", params: { review: { body: "Slow delivery but fine" } }, headers: auth_headers_for(@user), as: :json

    assert_response :success
    assert_equal ["pending", nil], review.reload.values_at(:status, :rejection_reason)
  end

  test "the team can't edit or delete a customer's review, only approve or reject it" do
    review = Review.create!(product: @product, user: @user, rating: 4, body: "Original body", status: "approved")

    patch "/api/v1/products/#{@product.id}/reviews/#{review.id}", params: { review: { body: "Rewritten by staff" } }, headers: auth_headers_for(users(:staff)), as: :json
    assert_response :forbidden
    delete "/api/v1/products/#{@product.id}/reviews/#{review.id}", headers: auth_headers_for(@admin), as: :json
    assert_response :forbidden
    assert_equal "Original body", review.reload.body
  end

  test "a rejection needs one of the listed reasons; approving clears it; staff can moderate" do
    review = Review.create!(product: @product, user: @user, rating: 2, body: "Disappointing", status: "pending")

    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "rejected" }, headers: auth_headers_for(users(:staff)), as: :json
    assert_response :unprocessable_entity
    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "rejected", rejection_reason: "too negative" }, headers: auth_headers_for(users(:staff)), as: :json
    assert_response :unprocessable_entity
    assert_equal "pending", review.reload.status

    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "rejected", rejection_reason: "personal_information" }, headers: auth_headers_for(users(:staff)), as: :json
    assert_response :success
    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "approved" }, headers: auth_headers_for(users(:staff)), as: :json
    assert_response :success
    assert_equal ["approved", nil], review.reload.values_at(:status, :rejection_reason)
  end

  test "every approval and rejection is in the activity log" do
    review = Review.create!(product: @product, user: @user, rating: 3, body: "Okay", status: "pending")
    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "rejected", rejection_reason: "spam_or_fake" }, headers: auth_headers_for(users(:staff)), as: :json
    patch "/api/v1/reviews/#{review.id}/moderate", params: { status: "approved" }, headers: auth_headers_for(users(:staff)), as: :json

    events = ActivityEvent.where(action: %w[review.approved review.rejected]).order(:id)
    assert_equal %w[review.rejected review.approved], events.map(&:action)
    assert_equal [users(:staff).id, "Review on “#{@product.name}”"], [events.first.actor_id, events.first.subject_label]
    assert_equal ["spam_or_fake", 3], events.first.metadata.values_at("rejection_reason", "rating")
  end

  test "the team's list says what waits, with the product and counts for each tab" do
    Review.create!(product: @product, user: @user, rating: 5, body: "Rev 1", status: "pending")
    Review.create!(product: @product, user: @other_user, rating: 4, body: "Rev 2", status: "approved")

    get "/api/v1/reviews", headers: auth_headers_for(users(:staff))

    assert_response :success
    assert_equal({ "pending" => 1, "approved" => 1, "rejected" => 0 }, response.parsed_body.dig("data", "meta", "status_counts"))
    assert_equal [@product.name, @product.slug], response.parsed_body.dig("data", "data", 0).values_at("product_name", "product_slug")
  end

  test "shoppers can't read or write reviews of a product that isn't on sale" do
    @product.update!(status: "inactive")

    get "/api/v1/products/#{@product.id}/reviews"
    assert_response :not_found

    get "/api/v1/products/#{@product.id}/reviews", headers: auth_headers_for(@admin)
    assert_response :success, "the team can still see them"
  end
end
