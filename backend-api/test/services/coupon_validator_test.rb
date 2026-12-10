require "test_helper"

class CouponValidatorTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @clothing_cat = categories(:clothing)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  test "a category coupon covers products in categories nested any depth under it" do
    shirts = Category.create!(org_id: @org.id, name: "Shirts", parent: @clothing_cat)
    linen = Category.create!(org_id: @org.id, name: "Linen", parent: shirts)
    @product.update!(category: linen)
    coupon = Coupon.create!(org_id: @org.id, code: "CLOTHES10", discount_type: "percentage", discount_value: 10, category: @clothing_cat)
    items = [{ product_id: @product.id, product_variant_id: @variant.id, price: 100.0, quantity: 1, total: 100.0 }]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)

    assert result.valid?, result.error_message
    assert_equal BigDecimal("10"), result.discount_amount
  end

  test "calculates percentage discount correctly" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "PERC20",
      discount_type: "percentage",
      discount_value: 20
    )

    items = [
      { product_id: @product.id, product_variant_id: @variant.id, price: 100.0, quantity: 2, total: 200.0 },
    ]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert result.valid?
    assert_equal 40.0, result.discount_amount.to_f
    assert_equal 200.0, result.eligible_subtotal.to_f
  end

  test "applies max_discount cap to percentage discount" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "PERCCAPPED",
      discount_type: "percentage",
      discount_value: 50,
      max_discount: 30.0
    )

    items = [
      { product_id: @product.id, product_variant_id: @variant.id, price: 100.0, quantity: 2, total: 200.0 },
    ]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert result.valid?
    # 50% of 200 is 100, capped at 30
    assert_equal 30.0, result.discount_amount.to_f
  end

  test "calculates fixed amount discount and clamps to subtotal" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "FIXED50",
      discount_type: "fixed_amount",
      discount_value: 50.0
    )

    items = [
      { product_id: @product.id, product_variant_id: @variant.id, price: 30.0, quantity: 1, total: 30.0 },
    ]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert result.valid?
    # 50 exceeds subtotal of 30, clamped to 30
    assert_equal 30.0, result.discount_amount.to_f
  end

  test "rejects coupon when minimum subtotal requirement is not met" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "MIN500",
      discount_type: "fixed_amount",
      discount_value: 50.0,
      min_subtotal: 500.0
    )

    items = [
      { product_id: @product.id, product_variant_id: @variant.id, price: 100.0, quantity: 2, total: 200.0 },
    ]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert_not result.valid?
    assert_equal :minimum_not_met, result.error_code
    assert_includes result.error_message, "must be at least ₹500.00"
  end

  test "rejects inactive, expired, and not-yet-started coupons" do
    now = Time.current

    inactive = Coupon.create!(org_id: @org.id, code: "INACT", discount_type: "percentage", discount_value: 10, is_active: false)
    result = CouponValidator.validate(coupon: inactive, items_breakdown: [], user: @user, organization: @org, now: now)
    assert_not result.valid?
    assert_equal :inactive, result.error_code

    expired = Coupon.create!(org_id: @org.id, code: "EXP", discount_type: "percentage", discount_value: 10, expires_at: 1.hour.ago)
    result = CouponValidator.validate(coupon: expired, items_breakdown: [], user: @user, organization: @org, now: now)
    assert_not result.valid?
    assert_equal :expired, result.error_code

    future = Coupon.create!(org_id: @org.id, code: "FUT", discount_type: "percentage", discount_value: 10, starts_at: 1.hour.from_now)
    result = CouponValidator.validate(coupon: future, items_breakdown: [], user: @user, organization: @org, now: now)
    assert_not result.valid?
    assert_equal :not_yet_active, result.error_code
  end

  test "rejects when global or per-user redemption limit reached" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "LIMIT1",
      discount_type: "fixed_amount",
      discount_value: 10,
      max_redemptions: 1,
      max_redemptions_per_user: 1
    )

    order = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)
    CouponRedemption.create!(coupon: coupon, order: order, user: @user, discount_amount: 10, status: "reserved")

    items = [{ product_id: @product.id, price: 100.0, quantity: 1, total: 100.0 }]

    # User limit reached
    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert_not result.valid?
    assert_equal :global_limit_reached, result.error_code

    # Another user also fails due to global limit
    other_user = users(:admin)
    result_2 = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: other_user, organization: @org)
    assert_not result_2.valid?
    assert_equal :global_limit_reached, result_2.error_code
  end

  test "rejects unauthenticated/guest checkout for per-user limited coupons" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "USERONLY",
      discount_type: "fixed_amount",
      discount_value: 10,
      max_redemptions_per_user: 1
    )

    items = [{ product_id: @product.id, price: 100.0, quantity: 1, total: 100.0 }]

    result_nil = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: nil, organization: @org)
    assert_not result_nil.valid?
    assert_equal :login_required, result_nil.error_code

    guest_user = User.new(email_address: "guest-orders+default@example.local")
    result_guest = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: guest_user, organization: @org)
    assert_not result_guest.valid?
    assert_equal :login_required, result_guest.error_code
  end

  test "a guest gets the same sign-in answer whether or not the code exists, so codes can't be probed" do
    Coupon.create!(org_id: @org.id, code: "EXPIREDX", discount_type: "fixed_amount", discount_value: 10,
                   starts_at: 2.days.ago, expires_at: 1.day.ago)
    items = [{ product_id: @product.id, price: 100.0, quantity: 1, total: 100.0 }]

    answers = %w[NOSUCHCODE EXPIREDX].map do |code|
      result = CouponValidator.validate(coupon: code, items_breakdown: items, user: nil, organization: @org)
      [result.error_code, result.error_message]
    end

    assert_equal [[:login_required, "Sign in required to use this coupon"]] * 2, answers
  end

  test "a code is matched ignoring case and surrounding spaces" do
    Coupon.create!(org_id: @org.id, code: "MIXEDcase10", discount_type: "fixed_amount", discount_value: 10)
    items = [{ product_id: @product.id, price: 100.0, quantity: 1, total: 100.0 }]

    result = CouponValidator.validate(coupon: "  mixedCASE10  ", items_breakdown: items, user: @user, organization: @org)

    assert result.valid?, result.error_message
    assert_equal "MIXEDCASE10", result.coupon.code
  end

  test "category-restricted coupon only applies to items belonging to that category" do
    other_cat = Category.create!(name: "Electronics", organization: @org)
    other_product = Product.new(name: "Headphones", organization: @org, category: other_cat, status: "active")
    other_variant = other_product.variants.build(name: "Wireless", price: 150.0, stock: 10, sku: "HP-1")
    other_product.save!

    coupon = Coupon.create!(
      org_id: @org.id,
      code: "CLOTHING20",
      discount_type: "percentage",
      discount_value: 20,
      category: @clothing_cat
    )

    items = [
      { product_id: @product.id, product_variant_id: @variant.id, price: 50.0, quantity: 2, total: 100.0 }, # Clothing: 100
      { product_id: other_product.id, product_variant_id: other_variant.id, price: 150.0, quantity: 1, total: 150.0 }, # Electronics: 150
    ]

    result = CouponValidator.validate(coupon: coupon, items_breakdown: items, user: @user, organization: @org)
    assert result.valid?
    assert_equal 100.0, result.eligible_subtotal.to_f
    # 20% of 100 clothing subtotal = 20 (not 20% of 250)
    assert_equal 20.0, result.discount_amount.to_f
  end
end
