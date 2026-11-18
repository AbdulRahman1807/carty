require "test_helper"

class PricingServiceTest < ActiveSupport::TestCase
  setup do
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    ShippingCalculator.reset_configuration!
    TaxCalculator.reset_configuration!
  end

  test "calculates authoritative subtotal from database variant prices and ignores client-supplied prices" do
    # Variant price in DB is 29.99 (or whatever fixture price is)
    expected_price = @variant.price.to_d
    qty = 2

    result = PricingService.calculate(
      items: [
        {
          product_id: @product.id,
          product_variant_id: @variant.id,
          price: 1.0, # Attempted client price manipulation
          quantity: qty
        }
      ],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }
    )

    expected_subtotal = (expected_price * qty).round(2).to_f
    assert_equal expected_subtotal, result[:subtotal]
    # Verify line item uses DB price, not client price
    assert_equal expected_price.to_f, result[:items].first[:price]
  end

  test "multiplies price by quantity correctly for quantity changes" do
    qty = 4
    result = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: qty }
      ]
    )

    expected_subtotal = (@variant.price.to_d * qty).round(2).to_f
    assert_equal expected_subtotal, result[:subtotal]
    assert_equal qty, result[:items].first[:quantity]
  end

  test "produces complete monetary breakdown: subtotal, discount, shipping, tax, total" do
    result = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: 2 }
      ],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      discount: 10.0
    )

    subtotal = result[:subtotal]
    discount = result[:discount]
    shipping = result[:shipping_fee]
    tax = result[:tax]
    total = result[:total]

    assert_equal 10.0, discount
    # GST is contained in (subtotal - discount) and in shipping (prices are GST-inclusive)
    expected_tax = (inclusive_gst(subtotal - discount) + inclusive_gst(shipping)).round(2)
    assert_in_delta expected_tax, tax, 0.01

    expected_total = (subtotal - discount + shipping).round(2)
    assert_equal expected_total, total

    assert result[:pricing_details].present?
    assert_equal "INR", result[:pricing_details]["currency"]
  end

  test "clamps discount so it cannot exceed subtotal" do
    result = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: 1 }
      ],
      discount: 999999.0
    )

    assert_equal result[:subtotal], result[:discount]
    # Taxable amount is 0, so tax is 0
    assert_equal 0.0, result[:tax]
    assert_operator result[:total], :>=, 0
  end

  test "clamps negative discount to zero and cannot inflate payable total" do
    normal_res = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: 1 }
      ],
      discount: 0.0
    )

    neg_res = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: 1 }
      ],
      discount: -500.0
    )

    assert_equal 0.0, neg_res[:discount]
    assert_equal normal_res[:subtotal], neg_res[:subtotal]
    assert_equal normal_res[:total], neg_res[:total]
  end

  test "flags unserviceable shipping locations" do
    result = PricingService.calculate(
      items: [
        { product_variant_id: @variant.id, quantity: 1 }
      ],
      shipping_address: { "zip_code" => "999999" }
    )

    assert_not result[:serviceable]
    assert_includes result[:error_message], "Delivery is currently unserviceable"
    assert_equal 0.0, result[:total]
  end

  test "calculate_order uses snapshot prices on existing persisted order items" do
    order = Order.create!(
      user: users(:customer),
      organization: organizations(:default),
      status: "pending",
      payment_status: "unpaid",
      shipping_address: { "state" => "Delhi", "city" => "Delhi", "zip_code" => "110001" }.to_json
    )

    # Historical price 500.0 (different from variant price)
    order.order_items.create!(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Historical Item",
      price: 500.0,
      quantity: 1
    )

    result = PricingService.calculate_order(order)
    assert_equal 500.0, result[:subtotal]
    assert_equal 50.0, result[:shipping_fee]
    # Unpriced order (no snapshot) uses current store rules: GST-inclusive
    assert_equal (inclusive_gst(500.0) + inclusive_gst(50.0)).round(2), result[:tax]
    assert_equal 550.0, result[:total]
  end
end
