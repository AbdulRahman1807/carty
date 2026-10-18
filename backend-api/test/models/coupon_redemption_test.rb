require "test_helper"

class CouponRedemptionTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @coupon = Coupon.create!(
      org_id: @org.id,
      code: "REDEMPTION10",
      discount_type: "fixed_amount",
      discount_value: 10,
      max_redemptions: 10,
      redemptions_count: 0
    )
    @order = Order.create!(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "pending",
      payment_status: "unpaid",
      coupon: @coupon
    )
  end

  test "creates redemption with reserved status" do
    redemption = CouponRedemption.create!(
      coupon: @coupon,
      order: @order,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    assert redemption.reserved?
    assert_not redemption.confirmed?
    assert_not redemption.released?
    assert_equal 0, @coupon.reload.redemptions_count
  end

  test "confirm! transitions status to confirmed and increments coupon redemptions_count" do
    redemption = CouponRedemption.create!(
      coupon: @coupon,
      order: @order,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    assert redemption.confirm!
    assert redemption.reload.confirmed?
    assert_equal 1, @coupon.reload.redemptions_count

    # Idempotent: Subsequent calls do not double-increment
    assert redemption.confirm!
    assert_equal 1, @coupon.reload.redemptions_count
  end

  test "release! transitions status to released and decrements redemptions_count if confirmed" do
    redemption = CouponRedemption.create!(
      coupon: @coupon,
      order: @order,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    redemption.confirm!
    assert_equal 1, @coupon.reload.redemptions_count

    assert redemption.release!
    assert redemption.reload.released?
    assert_equal 0, @coupon.reload.redemptions_count

    # Idempotent release
    assert redemption.release!
    assert_equal 0, @coupon.reload.redemptions_count
  end

  test "order.release_inventory! automatically releases coupon redemption" do
    variant = product_variants(:tshirt_medium)
    initial_stock = variant.stock

    @order.order_items.create!(
      product: products(:tshirt),
      product_variant: variant,
      price: variant.price,
      quantity: 1,
      total: variant.price
    )
    redemption = @order.create_coupon_redemption!(
      coupon: @coupon,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    assert redemption.reserved?
    assert @order.release_inventory!
    assert redemption.reload.released?
    assert_equal initial_stock + 1, variant.reload.stock
  end

  test "enforces single redemption per order" do
    CouponRedemption.create!(
      coupon: @coupon,
      order: @order,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    duplicate = CouponRedemption.new(
      coupon: @coupon,
      order: @order,
      user: @user,
      discount_amount: 10.0,
      status: "reserved"
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:order_id], "has already been taken"
  end
end
