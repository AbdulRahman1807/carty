require "test_helper"

class ReviewTest < ActiveSupport::TestCase
  include DeliveredOrders

  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @admin = users(:admin)
    @product = products(:tshirt)
  end

  test "valid review is created with pending status and org_id assigned from product" do
    review = Review.new(
      product: @product,
      user: @user,
      rating: 5,
      title: "Excellent quality",
      body: "The fabric feels premium and fits as expected."
    )

    assert review.valid?
    assert review.save
    assert_equal @org.id, review.org_id
    assert_equal "pending", review.status
    assert_not review.is_verified_purchase
  end

  test "destroying a product removes its reviews" do
    product = Product.new(name: "Short-lived tee", status: "active", org_id: @org.id, category: categories(:clothing))
    product.variants.build(name: "Short-lived tee M", sku: "GONE-#{SecureRandom.hex(3)}", price: 100, stock: 1)
    product.save!
    Review.create!(product: product, user: @user, rating: 5, body: "Lovely", status: "approved")

    assert_difference -> { Review.count }, -1 do
      product.destroy!
    end
    assert_not Product.exists?(product.id)
  end

  test "validates rating integer between 1 and 5" do
    [1, 2, 3, 4, 5].each do |val|
      r = Review.new(product: @product, user: @user, rating: val, body: "Good")
      assert r.valid?, "Rating #{val} should be valid"
    end

    [0, 6, -1, 3.5, nil].each do |val|
      r = Review.new(product: @product, user: @user, rating: val, body: "Good")
      assert_not r.valid?, "Rating #{val.inspect} should be invalid"
    end
  end

  test "validates status inclusion in allowed statuses" do
    %w[pending approved].each do |st|
      r = Review.new(product: @product, user: @user, rating: 4, body: "Good", status: st)
      assert r.valid?
    end
    assert Review.new(product: @product, user: @user, rating: 4, body: "Good", status: "rejected", rejection_reason: "spam_or_fake").valid?

    r_inv = Review.new(product: @product, user: @user, rating: 4, body: "Good", status: "published")
    assert_not r_inv.valid?
    assert_includes r_inv.errors[:status], "is not included in the list"
  end

  test "a guest's review belongs to its order, not an account, and takes the order's name" do
    @store = @org
    @variant = product_variants(:tshirt_medium)
    first = delivered_order
    second = delivered_order(email: "asha@example.com")

    review = Review.create!(product: @product, order: first, rating: 5, body: "Great")
    Review.create!(product: @product, order: second, rating: 4, body: "Good")

    assert_nil review.user_id
    assert_equal ["Riya Kumari Sen", "riya@example.com"], [review.author_name, review.author_email]
    assert_equal 2, Review.where(user_id: nil, product_id: @product.id).count, "guests don't collide with each other"
    duplicate = Review.new(product: @product, order: first, rating: 1, body: "Again")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:order_id], "has already been used to review this product"
  end

  test "a review needs an author: an account or an order" do
    review = Review.new(product: @product, rating: 5, body: "Nobody wrote this")

    assert_not review.valid?
    assert_includes review.errors[:base], "A review needs an author: a customer account or an order"
    assert_equal @user.name, Review.new(product: @product, user: @user, rating: 5, body: "Mine").author_name
  end

  test "a rejection has one of the listed reasons, and other states have none" do
    review = Review.new(product: @product, user: @user, rating: 3, body: "Okay", status: "rejected")
    assert_not review.valid?
    review.rejection_reason = "too negative"
    assert_not review.valid?
    assert_equal %w[spam_or_fake abusive off_topic personal_information author_requested_removal other], Review::REJECTION_REASONS
    Review::REJECTION_REASONS.each { |reason| assert Review.new(product: @product, user: @user, rating: 3, body: "Okay", status: "rejected", rejection_reason: reason).valid? }

    approved = Review.new(product: @product, user: @user, rating: 3, body: "Okay", status: "approved", rejection_reason: "abusive")
    assert approved.valid?
    assert_nil approved.rejection_reason, "only a rejection keeps a reason"
  end

  test "validates body presence and length" do
    empty_rev = Review.new(product: @product, user: @user, rating: 4, body: "")
    assert_not empty_rev.valid?
    assert_includes empty_rev.errors[:body], "can't be blank"

    long_body = "a" * 5001
    too_long = Review.new(product: @product, user: @user, rating: 4, body: long_body)
    assert_not too_long.valid?
    assert_includes too_long.errors[:body], "is too long (maximum is 5000 characters)"
  end

  test "enforces single review per customer per product" do
    Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      body: "First review"
    )

    duplicate = Review.new(
      product: @product,
      user: @user,
      rating: 4,
      body: "Second review"
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:user_id], "has already reviewed this product"

    # Also test DB level unique constraint
    assert_raises(ActiveRecord::RecordNotUnique) do
      duplicate.save!(validate: false)
    end
  end

  test "moderate! updates status, timestamp, and moderator" do
    review = Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      body: "Awaiting approval"
    )

    assert review.pending?
    assert review.moderate!("approved", @admin, "LGTM")
    assert review.reload.approved?
    assert_equal @admin, review.moderated_by
    assert_equal "LGTM", review.moderation_note
    assert_not_nil review.moderated_at
  end

  test "product rating cache automatically synchronizes upon approval, moderation, and deletion" do
    assert_equal 0, @product.reload.reviews_count
    assert_equal 0.0, @product.average_rating.to_f

    # Create review in pending state: product aggregates MUST NOT change
    review = Review.create!(
      product: @product,
      user: @user,
      rating: 4,
      body: "Pending review"
    )
    assert_equal 0, @product.reload.reviews_count
    assert_equal 0.0, @product.average_rating.to_f

    # Approve review: product aggregates update immediately
    review.moderate!("approved", @admin)
    assert_equal 1, @product.reload.reviews_count
    assert_equal 4.0, @product.average_rating.to_f

    # Add second approved review from another user
    other_user = users(:admin)
    review_2 = Review.create!(
      product: @product,
      user: other_user,
      rating: 5,
      body: "Second approved",
      status: "approved"
    )
    # Average of 4 and 5 is 4.5
    assert_equal 2, @product.reload.reviews_count
    assert_equal 4.5, @product.average_rating.to_f

    # Rejecting review1 drops it from aggregates
    review.moderate!("rejected", @admin, reason: "off_topic")
    assert_equal 1, @product.reload.reviews_count
    assert_equal 5.0, @product.average_rating.to_f

    # Deleting review2 resets aggregates to 0
    review_2.destroy!
    assert_equal 0, @product.reload.reviews_count
    assert_equal 0.0, @product.average_rating.to_f
  end

  test "changing rating on an approved review immediately updates product aggregate cache" do
    review = Review.create!(
      product: @product,
      user: @user,
      rating: 5,
      body: "Initial 5 star",
      status: "approved"
    )
    assert_equal 1, @product.reload.reviews_count
    assert_equal 5.0, @product.average_rating.to_f

    # Update rating to 3
    review.update!(rating: 3)
    assert_equal 1, @product.reload.reviews_count
    assert_equal 3.0, @product.average_rating.to_f

    # Add second review with rating 4
    user_2 = User.create!(
      email_address: "reviewer2_unique@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )
    Review.create!(
      product: @product,
      user: user_2,
      rating: 4,
      body: "Good 4 star",
      status: "approved"
    )
    # Average of 3 and 4 is 3.5
    assert_equal 2, @product.reload.reviews_count
    assert_equal 3.5, @product.average_rating.to_f

    # Deleting review drops count back to 1 and avg to 4.0
    review.destroy!
    assert_equal 1, @product.reload.reviews_count
    assert_equal 4.0, @product.average_rating.to_f
  end

  test "concurrent moderation, editing, and deletion operations maintain strict aggregate consistency" do
    reviews = 6.times.map do |i|
      u = User.create!(
        email_address: "concurrent_rev_user_#{i}@example.com",
        password: "password123",
        role: "customer",
        organization: @org
      )
      Review.create!(
        product: @product,
        user: u,
        rating: (i % 5) + 1,
        body: "Concurrent review #{i}",
        status: "pending"
      )
    end

    threads = []
    # 2 threads approving
    reviews[0..1].each do |rev|
      threads << Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          rev.moderate!("approved", @admin)
        end
      end
    end

    # 2 threads rejecting
    reviews[2..3].each do |rev|
      threads << Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          rev.moderate!("rejected", @admin)
        end
      end
    end

    # 1 thread approving then modifying rating
    threads << Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        reviews[4].moderate!("approved", @admin)
        reviews[4].update!(rating: 5)
      end
    end

    # 1 thread approving then deleting
    threads << Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        reviews[5].moderate!("approved", @admin)
        reviews[5].destroy!
      end
    end

    threads.each(&:join)

    # Invariants check
    approved = @product.reviews.approved
    expected_count = approved.count
    expected_avg = expected_count.positive? ? approved.average(:rating).to_d.round(2, BigDecimal::ROUND_HALF_UP).to_f : 0.0

    @product.reload
    assert_equal expected_count, @product.reviews_count
    assert_equal expected_avg, @product.average_rating.to_f
  end
end
