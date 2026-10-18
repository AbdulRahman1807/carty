require "test_helper"

class ProductRatingServiceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @product = products(:tshirt)
  end

  test "returns empty aggregates when product has no reviews" do
    aggregates = ProductRatingService.aggregates_for(@product)

    assert_equal 0, aggregates[:reviews_count]
    assert_equal 0.0, aggregates[:average_rating]
    assert_equal({ 1 => 0, 2 => 0, 3 => 0, 4 => 0, 5 => 0 }, aggregates[:rating_distribution])
  end

  test "calculates average rating, total count, and distribution for approved reviews" do
    u1 = users(:customer)
    u2 = users(:admin)
    u3 = User.create!(
      email_address: "reviewer3@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )

    # 1 review with rating 5, 2 reviews with rating 4
    Review.create!(product: @product, user: u1, rating: 5, body: "Great", status: "approved")
    Review.create!(product: @product, user: u2, rating: 4, body: "Good", status: "approved")
    Review.create!(product: @product, user: u3, rating: 4, body: "Nice", status: "approved")

    # Pending and rejected reviews (MUST be ignored)
    u4 = User.create!(email_address: "reviewer4@example.com", password: "password123", role: "customer", organization: @org)
    u5 = User.create!(email_address: "reviewer5@example.com", password: "password123", role: "customer", organization: @org)
    Review.create!(product: @product, user: u4, rating: 1, body: "Pending", status: "pending")
    Review.create!(product: @product, user: u5, rating: 1, body: "Spam", status: "rejected")

    aggregates = ProductRatingService.aggregates_for(@product)

    # (5 + 4 + 4) / 3 = 13 / 3 = 4.33
    assert_equal 3, aggregates[:reviews_count]
    assert_equal 4.33, aggregates[:average_rating]
    assert_equal 1, aggregates[:rating_distribution][5]
    assert_equal 2, aggregates[:rating_distribution][4]
    assert_equal 0, aggregates[:rating_distribution][3]
    assert_equal 0, aggregates[:rating_distribution][2]
    assert_equal 0, aggregates[:rating_distribution][1] # Pending/rejected 1s not counted
  end
end
