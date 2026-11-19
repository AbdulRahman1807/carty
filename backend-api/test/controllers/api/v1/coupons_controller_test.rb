require "test_helper"

class Api::V1::CouponsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  test "POST /api/v1/coupons/validate validates coupon without persisting redemption" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "VALID15",
      discount_type: "percentage",
      discount_value: 15,
      max_redemptions: 10
    )

    initial_redemptions = coupon.redemptions_count

    post "/api/v1/coupons/validate",
         params: {
           code: "VALID15",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
           ],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :success
    body = response.parsed_body
    assert_equal true, body["data"]["valid"]
    assert_equal coupon.id, body["data"]["coupon_id"]
    assert_equal "VALID15", body["data"]["code"]
    assert_equal BigDecimal("15"), BigDecimal(body["data"]["discount_value"])

    # Verify NO redemption was persisted
    assert_equal initial_redemptions, coupon.reload.redemptions_count
    assert_equal 0, CouponRedemption.where(coupon_id: coupon.id).count
  end

  test "POST /api/v1/coupons/validate returns 422 for expired coupon" do
    Coupon.create!(
      org_id: @org.id,
      code: "PASTEXPIRED",
      discount_type: "percentage",
      discount_value: 10,
      expires_at: 1.day.ago
    )

    post "/api/v1/coupons/validate",
         params: {
           code: "PASTEXPIRED",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Coupon has expired"
  end

  test "POST /api/v1/coupons/validate returns 422 when minimum subtotal requirement is not met" do
    Coupon.create!(
      org_id: @org.id,
      code: "MIN1000",
      discount_type: "fixed_amount",
      discount_value: 100,
      min_subtotal: 1000.0
    )

    post "/api/v1/coupons/validate",
         params: {
           code: "MIN1000",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }, # 29.99 < 1000
           ],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Order subtotal must be at least"
  end

  test "POST /api/v1/coupons/validate returns 404 for unknown coupon code" do
    post "/api/v1/coupons/validate",
         params: {
           code: "NONEXISTENT",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :not_found
    body = response.parsed_body
    assert_includes body["error"], "Coupon not found"
  end

  test "POST /api/v1/coupons/validate returns 400 when missing required parameters" do
    post "/api/v1/coupons/validate",
         params: { code: "" },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :bad_request
  end
end
