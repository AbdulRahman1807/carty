require "test_helper"

# The cart's totals are priced by the server, for signed-in and guest carts alike, so the
# browser shows them and adds nothing up.
class CartSummaryTest < ActionDispatch::IntegrationTest
  ADDRESS = { "full_name" => "Asha", "address" => "1 MG Road", "city" => "Pune", "state" => "Maharashtra", "zip_code" => "411001", "country" => "IN" }.freeze

  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium) # ₹29.99
    ShippingCalculator.reset_configuration!
    TaxCalculator.reset_configuration!
  end

  def guest_summary(items)
    post "/api/v1/cart/summary", params: { items: items }, as: :json
    response.parsed_body["data"]
  end

  def money(value) = BigDecimal(value)

  test "a signed-in cart arrives with its subtotal, estimated shipping and total" do
    post add_api_v1_cart_url, params: { product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 3 },
                              headers: auth_headers_for(@customer), as: :json
    assert_response :success
    summary = response.parsed_body["data"]["summary"]

    assert_equal true, summary["estimated"]
    assert_equal money("89.97"), money(summary["subtotal"])
    assert_equal money("50"), money(summary["shipping_fee"]), "flat rate below the free-shipping threshold"
    assert_equal money("139.97"), money(summary["total"]), "GST is inside the prices"
    assert_equal true, summary["tax_inclusive"]
    assert money(summary["tax"]).positive?
    assert_equal money("999"), money(summary["free_shipping_threshold"])
    assert_equal money("909.03"), money(summary["free_shipping_remaining"])
  end

  test "a guest cart is priced the same way, at the store's prices, without signing in" do
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 3, price: "0.01" }])

    assert_response :success
    assert_equal money("89.97"), money(summary["subtotal"]), "the price sent by the browser is ignored"
    assert_equal money("139.97"), money(summary["total"])
    line = summary["lines"].sole
    assert_equal({ "product_variant_id" => @variant.id, "quantity" => 3, "price" => "29.99", "total" => "89.97", "available" => true }, line)
  end

  test "the estimate matches the checkout quote for a standard delivery address" do
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 2 }])

    post "/api/v1/orders/preview",
         params: { items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 2 }], shipping_address: ADDRESS },
         headers: auth_headers_for(@customer), as: :json
    quote = response.parsed_body["data"]

    %w[subtotal shipping_fee tax total].each { |key| assert_equal money(quote[key]), money(summary[key]), key }
  end

  test "items that cannot be bought are listed but left out of the totals" do
    @variant.update!(stock: 0)
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 1 }, { product_variant_id: 0, quantity: 1 }, { product_variant_id: 999_999, quantity: 2 }])

    assert_response :success
    assert_equal [false, false], summary["lines"].pluck("available"), "unknown ids are dropped or unavailable"
    assert_nil summary["lines"].last["price"]
    assert_equal money("0"), money(summary["subtotal"])
    assert_equal money("0"), money(summary["total"])
  end

  test "shipping is free at the threshold, and stores without free shipping charge the flat rate" do
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 34 }]) # ₹1,019.66
    assert_equal money("0"), money(summary["shipping_fee"])
    assert_equal money("0"), money(summary["free_shipping_remaining"])
    assert_equal money(summary["subtotal"]), money(summary["total"])

    @store.update!(business_settings: @store.business_settings.merge("free_shipping_threshold" => 0, "shipping_flat_rate" => "75.50"))
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 34 }])
    assert_equal money("75.50"), money(summary["shipping_fee"])
    assert_nil summary["free_shipping_threshold"]
    assert_nil summary["free_shipping_remaining"]
  end

  test "with prices before GST, the total adds GST on top" do
    @store.update!(business_settings: @store.business_settings.merge("prices_include_tax" => false))
    summary = guest_summary([{ product_variant_id: @variant.id, quantity: 1 }])

    assert_equal false, summary["tax_inclusive"]
    assert money(summary["tax"]).positive?
    assert_equal money(summary["subtotal"]) + money(summary["shipping_fee"]) + money(summary["tax"]), money(summary["total"])
  end

  test "a draft store's cart is not priced for the public" do
    @store.update_columns(status: "draft")
    without_tenant do
      post "/api/v1/cart/summary", params: { items: [{ product_variant_id: @variant.id, quantity: 1 }] }, as: :json
    end
    assert_response :forbidden
  end
end
