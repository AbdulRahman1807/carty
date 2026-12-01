require "test_helper"

class CouponTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @category = categories(:clothing)
  end

  test "codes are letters, numbers, hyphens and underscores" do
    assert Coupon.new(org_id: @org.id, code: "diwali-24_off", discount_type: "fixed_amount", discount_value: 50).valid?

    coupon = Coupon.new(org_id: @org.id, code: "SAVE 10%", discount_type: "fixed_amount", discount_value: 50)
    assert_not coupon.valid?
    assert_includes coupon.errors[:code], "can only have letters, numbers, hyphens and underscores (up to 40)"
  end

  test "every code has a per-customer limit" do
    coupon = Coupon.new(org_id: @org.id, code: "NOLIMIT", discount_type: "fixed_amount", discount_value: 50, max_redemptions_per_user: nil)

    assert_not coupon.valid?
    assert_includes coupon.errors[:max_redemptions_per_user], "can't be blank"
  end

  test "a coupon's category must belong to the same store" do
    other_store = Organization.create!(name: "Other Store", slug: "other-store-coupons")
    foreign = Category.create!(org_id: other_store.id, name: "Foreign")
    coupon = Coupon.new(org_id: @org.id, code: "FOREIGNCAT", discount_type: "fixed_amount", discount_value: 50, category: foreign)

    assert_not coupon.valid?
    assert_includes coupon.errors[:category], "must belong to this store"
  end

  test "normalizes coupon code to uppercase and strips whitespace" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "  save10  ",
      discount_type: "percentage",
      discount_value: 10
    )

    assert_equal "SAVE10", coupon.code
  end

  test "enforces uniqueness of code scoped to organization" do
    Coupon.create!(
      org_id: @org.id,
      code: "UNIQUE20",
      discount_type: "percentage",
      discount_value: 20
    )

    duplicate = Coupon.new(
      org_id: @org.id,
      code: "unique20",
      discount_type: "fixed_amount",
      discount_value: 50
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:code], "has already been taken"
  end

  test "validates discount_type inclusion" do
    valid_percentage = Coupon.new(org_id: @org.id, code: "PERC", discount_type: "percentage", discount_value: 15)
    valid_fixed = Coupon.new(org_id: @org.id, code: "FIXED", discount_type: "fixed_amount", discount_value: 50)
    invalid_type = Coupon.new(org_id: @org.id, code: "INV", discount_type: "bogus", discount_value: 10)

    assert valid_percentage.valid?
    assert valid_fixed.valid?
    assert_not invalid_type.valid?
  end

  test "percentage discount cannot exceed 100% or be negative" do
    coupon_over = Coupon.new(org_id: @org.id, code: "OVER", discount_type: "percentage", discount_value: 105)
    coupon_zero = Coupon.new(org_id: @org.id, code: "ZERO", discount_type: "percentage", discount_value: 0)

    assert_not coupon_over.valid?
    assert_includes coupon_over.errors[:discount_value], "percentage discount cannot exceed 100%"

    assert_not coupon_zero.valid?
    assert_includes coupon_zero.errors[:discount_value], "must be greater than 0"
  end

  test "validates starts_at before expires_at" do
    coupon = Coupon.new(
      org_id: @org.id,
      code: "TIMERANGE",
      discount_type: "percentage",
      discount_value: 10,
      starts_at: 1.day.from_now,
      expires_at: 1.day.ago
    )

    assert_not coupon.valid?
    assert_includes coupon.errors[:expires_at], "must be after start time"
  end

  test "active_in_time_window returns correct boolean" do
    now = Time.current

    active_coupon = Coupon.create!(
      org_id: @org.id,
      code: "ACTIVE",
      discount_type: "percentage",
      discount_value: 10,
      is_active: true,
      starts_at: 1.day.ago,
      expires_at: 1.day.from_now
    )
    assert active_coupon.active_in_time_window?(now)

    inactive_coupon = Coupon.create!(
      org_id: @org.id,
      code: "INACTIVE",
      discount_type: "percentage",
      discount_value: 10,
      is_active: false
    )
    assert_not inactive_coupon.active_in_time_window?(now)

    not_yet_coupon = Coupon.create!(
      org_id: @org.id,
      code: "NOTYET",
      discount_type: "percentage",
      discount_value: 10,
      starts_at: 2.hours.from_now
    )
    assert_not not_yet_coupon.active_in_time_window?(now)

    expired_coupon = Coupon.create!(
      org_id: @org.id,
      code: "EXPIRED",
      discount_type: "percentage",
      discount_value: 10,
      expires_at: 2.hours.ago
    )
    assert_not expired_coupon.active_in_time_window?(now)
  end

  test "global and per-user limits count active redemptions" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "LIMITED",
      discount_type: "fixed_amount",
      discount_value: 50,
      max_redemptions: 2,
      max_redemptions_per_user: 1
    )

    order_1 = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)
    order_2 = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)

    redemption_1 = CouponRedemption.create!(coupon: coupon, order: order_1, user: @user, discount_amount: 50, status: "reserved")
    assert_equal 1, coupon.active_redemptions_count
    assert coupon.user_limit_reached?(@user)
    assert_not coupon.global_limit_reached?

    CouponRedemption.create!(coupon: coupon, order: order_2, user: @user, discount_amount: 50, status: "confirmed")
    assert_equal 2, coupon.active_redemptions_count
    assert coupon.global_limit_reached?

    # Released redemption does not count towards active limits
    redemption_1.update!(status: "released")
    assert_equal 1, coupon.active_redemptions_count
    assert_not coupon.global_limit_reached?
  end
end
