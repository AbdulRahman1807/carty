require "test_helper"

class ShippingCalculatorTest < ActiveSupport::TestCase
  setup do
    ShippingCalculator.reset_configuration!
  end

  teardown do
    ShippingCalculator.reset_configuration!
  end

  test "calculates standard flat rate when subtotal is below free shipping threshold" do
    result = ShippingCalculator.calculate(
      subtotal: 500.0,
      address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }
    )

    assert result.serviceable
    assert_equal 50.0, result.shipping_fee.to_f
    assert_equal false, result.free_shipping
    assert_equal "standard_flat_rate", result.rule_applied
  end

  test "applies free shipping when subtotal meets or exceeds threshold" do
    result = ShippingCalculator.calculate(
      subtotal: 999.0,
      address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }
    )

    assert result.serviceable
    assert_equal 0.0, result.shipping_fee.to_f
    assert_equal true, result.free_shipping
    assert_equal "free_shipping_threshold", result.rule_applied
  end

  test "applies regional surcharge for remote zones" do
    result = ShippingCalculator.calculate(
      subtotal: 400.0,
      address: { "state" => "Ladakh", "city" => "Leh", "zip_code" => "194101" }
    )

    assert result.serviceable
    # 50 base flat rate + 100 remote surcharge = 150
    assert_equal 150.0, result.shipping_fee.to_f
    assert_equal false, result.free_shipping
    assert_equal "regional_remote_zone", result.rule_applied
  end

  test "validates 6-digit postal code format" do
    valid_res = ShippingCalculator.serviceability({ "zip_code" => "560001" })
    assert valid_res[:serviceable]
    assert_nil valid_res[:error_message]

    # Less than 6 digits
    short_res = ShippingCalculator.serviceability({ "zip_code" => "12345" })
    assert_not short_res[:serviceable]
    assert_includes short_res[:error_message], "Invalid 6-digit postal code format"

    # Non-numeric
    alpha_res = ShippingCalculator.serviceability({ "zip_code" => "56000A" })
    assert_not alpha_res[:serviceable]
    assert_includes alpha_res[:error_message], "Invalid 6-digit postal code format"

    # Starting with 0
    zero_res = ShippingCalculator.serviceability({ "zip_code" => "012345" })
    assert_not zero_res[:serviceable]
    assert_includes zero_res[:error_message], "Invalid 6-digit postal code format"

    # Missing postal code when address details are supplied
    missing_pin = ShippingCalculator.serviceability({ "address" => "123 Main St", "city" => "Bengaluru" })
    assert_not missing_pin[:serviceable]
    assert_includes missing_pin[:error_message], "Postal code is required"
  end

  test "identifies blacklisted/unserviceable pincodes" do
    res = ShippingCalculator.serviceability({ "zip_code" => "999999" })
    assert_not res[:serviceable]
    assert_includes res[:error_message], "Delivery is currently unserviceable"

    calc = ShippingCalculator.calculate(
      subtotal: 500.0,
      address: { "zip_code" => "999999", "state" => "Delhi" }
    )
    assert_not calc.serviceable
    assert_equal "unserviceable_location", calc.rule_applied
  end

  test "returns no address provided rule when address is empty or nil" do
    res = ShippingCalculator.calculate(subtotal: 500.0, address: {})
    assert res.serviceable
    assert_equal 0.0, res.shipping_fee.to_f
    assert_equal "no_address_provided", res.rule_applied

    nil_res = ShippingCalculator.calculate(subtotal: 500.0, address: nil)
    assert nil_res.serviceable
    assert_equal 0.0, nil_res.shipping_fee.to_f
  end

  test "handles JSON string address input safely" do
    json_addr = { state: "Maharashtra", city: "Mumbai", zip_code: "400001" }.to_json
    res = ShippingCalculator.calculate(subtotal: 300.0, address: json_addr)
    assert res.serviceable
    assert_equal 50.0, res.shipping_fee.to_f
    assert_equal "standard_flat_rate", res.rule_applied
  end
end
