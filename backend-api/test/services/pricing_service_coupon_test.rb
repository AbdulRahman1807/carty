require "test_helper"

class PricingServiceCouponTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    ShippingCalculator.reset_configuration!
  end

  test "calculates order with percentage coupon and snapshots coupon metadata" do
    Coupon.create!(
      org_id: @org.id,
      code: "DISCOUNT10",
      discount_type: "percentage",
      discount_value: 10,
      min_subtotal: 50.0
    )

    address = { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }
    # 2 shirts @ 29.99 = 59.98 subtotal
    result = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 2 }],
      shipping_address: address,
      coupon_code: "DISCOUNT10",
      user: @user,
      organization: @org
    )

    subtotal = (29.99 * 2).round(2) # 59.98
    expected_discount = (subtotal * 0.10).round(2) # 6.00
    net_goods = subtotal - expected_discount # 53.98
    # GST-inclusive pricing: 18% GST contained in goods and in the 50.0 standard shipping fee
    expected_tax = (inclusive_gst(net_goods) + inclusive_gst(50.0)).round(2)
    expected_total = (net_goods + 50.0).round(2)

    assert_equal subtotal, result[:subtotal]
    assert_equal expected_discount, result[:discount]
    assert_equal 50.0, result[:shipping_fee]
    assert_equal expected_tax, result[:tax]
    assert_equal expected_total, result[:total]

    # Verify snapshot
    snapshot = result[:pricing_details]
    assert_equal "DISCOUNT10", snapshot["coupon"]["code"]
    assert_equal BigDecimal("6.00"), BigDecimal(snapshot["coupon"]["discount_amount"])
    assert_equal "percentage", snapshot["coupon"]["discount_type"]
  end

  test "calculates order with fixed amount coupon" do
    Coupon.create!(
      org_id: @org.id,
      code: "FLAT20",
      discount_type: "fixed_amount",
      discount_value: 20.0
    )

    address = { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }
    result = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 2 }],
      shipping_address: address,
      coupon_code: "FLAT20",
      user: @user,
      organization: @org
    )

    assert_equal 59.98, result[:subtotal]
    assert_equal 20.0, result[:discount]
  end

  test "free shipping threshold uses gross merchandise subtotal basis" do
    # Configure free shipping threshold at 100.0
    ShippingCalculator.free_shipping_threshold = 100.0

    Coupon.create!(
      org_id: @org.id,
      code: "BIG30",
      discount_type: "fixed_amount",
      discount_value: 30.0
    )

    # 4 items @ 29.99 = 119.96 gross subtotal (>= 100 threshold)
    # Net subtotal after coupon is 89.96
    # Free shipping is qualified on gross merchandise value
    result = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 4 }],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      coupon_code: "BIG30",
      user: @user,
      organization: @org
    )

    assert_equal 119.96, result[:subtotal]
    assert_equal 30.0, result[:discount]
    assert_equal 0.0, result[:shipping_fee], "Free shipping must qualify based on gross subtotal"
    assert result[:pricing_details]["shipping_details"]["free_shipping"]
  end

  test "invalid or expired coupon raises PricingError and cannot reduce payable amount" do
    Coupon.create!(
      org_id: @org.id,
      code: "EXPIREDNOW",
      discount_type: "percentage",
      discount_value: 50,
      expires_at: 1.day.ago
    )

    assert_raises(PricingService::PricingError) do
      PricingService.calculate(
        items: [{ product_variant_id: @variant.id, quantity: 1 }],
        coupon_code: "EXPIREDNOW",
        user: @user,
        organization: @org
      )
    end
  end

  test "historical order recalculation preserves historical price and discount even if coupon is expired" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "OLDCOUPON",
      discount_type: "fixed_amount",
      discount_value: 15.0,
      is_active: false # Now inactive
    )

    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }.to_json,
      coupon: coupon,
      coupon_code: coupon.code,
      discount: 15.0
    )
    order.order_items.build(
      product: @product,
      product_variant: @variant,
      product_name: @product.name,
      price: 29.99,
      quantity: 2,
      total: 59.98
    )
    order.save!

    recalc = PricingService.calculate_order(order)
    # Must preserve the historical discount and not fail on inactive coupon
    assert_equal 59.98, recalc[:subtotal]
    assert_equal 15.0, recalc[:discount]
    assert_equal "OLDCOUPON", recalc[:pricing_details]["coupon"]["code"]
  end

  test "a quote below ₹1 is refused: nothing could be paid for it" do
    ShippingCalculator.free_shipping_threshold = 1
    Coupon.create!(org_id: @org.id, code: "FREEALL", discount_type: "percentage", discount_value: 100)

    error = assert_raises(PricingService::PricingError) do
      PricingService.quote(items: [{ product_variant_id: @variant.id, quantity: 1 }], coupon_code: "FREEALL", user: @user, organization: @org,
                           shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" })
    end
    assert_match "at least ₹1.00", error.message
  end
end
