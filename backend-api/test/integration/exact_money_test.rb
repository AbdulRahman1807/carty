require "test_helper"

# Money stays exact from the price lookup to the gateway: BigDecimal in Ruby, decimal strings in
# JSON and in the stored price breakdown, whole paise for Razorpay. Float never carries an amount.
class ExactMoneyTest < ActionDispatch::IntegrationTest
  ADDRESS = { "full_name" => "Asha", "address" => "1 MG Road", "city" => "Pune", "state" => "Maharashtra", "zip_code" => "411001", "country" => "IN" }.freeze

  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
    ShippingCalculator.reset_configuration!
    TaxCalculator.reset_configuration!
  end

  # Every leaf of a nested Hash/Array.
  def leaves(value, &block)
    case value
    when Hash then value.each_value { |v| leaves(v, &block) }
    when Array then value.each { |v| leaves(v, &block) }
    else yield value
    end
  end

  test "pricing returns BigDecimal amounts and never a Float" do
    @variant.update!(price: BigDecimal("33.33"))
    result = PricingService.calculate(items: [{ product_variant_id: @variant.id, quantity: 3 }], shipping_address: ADDRESS, organization: @store)

    assert_equal BigDecimal("99.99"), result[:subtotal]
    %i[subtotal discount shipping_fee tax total].each { |key| assert_kind_of BigDecimal, result[key], key }
    assert_kind_of BigDecimal, result[:items].first[:price]
    leaves(result.except(:pricing_details)) { |leaf| assert_not_kind_of Float, leaf }
  end

  test "the stored price breakdown holds amounts as exact decimal strings" do
    result = PricingService.calculate(items: [{ product_variant_id: @variant.id, quantity: 3 }], shipping_address: ADDRESS, organization: @store)
    snapshot = result[:pricing_details]

    assert_equal "89.97", snapshot["subtotal"]
    assert_equal result[:total], BigDecimal(snapshot["total"])
    assert_equal result[:tax], BigDecimal(snapshot["tax_details"]["tax_amount"])
    leaves(snapshot) { |leaf| assert_not_kind_of Float, leaf }
    assert_equal snapshot, JSON.parse(snapshot.to_json), "stored exactly as it will be read back"
  end

  test "an order priced from an older snapshot, with numbers instead of strings, prices the same" do
    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: ADDRESS.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: @variant.price, quantity: 2, total: @variant.price * 2)
    order.recalculate_totals
    current = order.reload.total

    legacy = JSON.parse(order.pricing_details.to_json)
    legacy["tax_details"]["rate"] = legacy["tax_details"]["rate"].to_f
    legacy["shipping_details"].transform_values! { |v| v.is_a?(String) && v.match?(/\A-?\d+(\.\d+)?\z/) ? v.to_f : v }
    order.update_columns(pricing_details: legacy)

    assert_equal current, PricingService.calculate_order(order.reload)[:total]
  end

  test "the checkout quote sends every amount as a decimal string" do
    post "/api/v1/orders/preview",
         params: { items: [{ product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 2 }], shipping_address: ADDRESS },
         headers: auth_headers_for(@customer), as: :json
    assert_response :success
    data = response.parsed_body["data"]

    %w[subtotal discount shipping_fee tax total].each { |key| assert_kind_of String, data[key], key }
    assert_equal BigDecimal("59.98"), BigDecimal(data["subtotal"])
    assert_equal "29.99", data["items"].first["price"]
  end

  test "the cart sends prices and line totals as decimal strings" do
    post add_api_v1_cart_url, params: { product_id: @variant.product_id, product_variant_id: @variant.id, quantity: 3 },
                              headers: auth_headers_for(@customer), as: :json
    assert_response :success

    get "/api/v1/cart", headers: auth_headers_for(@customer), as: :json
    assert_response :success
    item = response.parsed_body["data"]["items"].find { |i| i["product_variant_id"] == @variant.id }
    assert_equal "29.99", item["price"]
    assert_equal "89.97", item["total"]
  end

  test "Razorpay is asked for the order total in whole paise" do
    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: ADDRESS.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: BigDecimal("1899.55"), quantity: 1, total: BigDecimal("1899.55"))
    order.update_columns(total: BigDecimal("1899.55"))

    assert_equal 189_955, Inr.to_paise(order.reload.total)
  end

  test "a manual refund in paise must be a whole number of paise" do
    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: ADDRESS.to_json)
    payment = order.payments.create!(amount: BigDecimal("100"), currency: "INR", status: "completed", provider: "razorpay", payment_reference: "order_exact_money")

    post api_v1_payments_refund_url, params: { payment_id: payment.id, amount_paise: "1250.5", idempotency_key: "exact_money_refund_1" },
                                     headers: auth_headers_for(users(:admin)), as: :json

    assert_response :unprocessable_entity
    assert_match "whole number of paise", response.parsed_body["error"]
    assert_empty payment.refund_operations
  end

  test "store shipping amounts must be whole paise, not floats or text" do
    @store.business_settings = @store.business_settings.merge("shipping_flat_rate" => "49.999")
    assert_not @store.valid?
    assert_includes @store.errors[:business_settings].join, "shipping_flat_rate must be a non-negative amount"

    @store.business_settings = @store.business_settings.merge("shipping_flat_rate" => "abc")
    assert_not @store.valid?

    @store.business_settings = @store.business_settings.merge("shipping_flat_rate" => 49.99, "free_shipping_threshold" => "999")
    assert @store.valid?, @store.errors.full_messages.to_sentence
  end

  test "storefront policies send amounts as decimal strings" do
    @store.update!(business_settings: @store.business_settings.merge("shipping_flat_rate" => 49.5, "free_shipping_threshold" => 999))
    policies = @store.public_storefront_config.as_json["policies"]

    assert_equal "49.5", policies["shipping_flat_rate"]
    assert_equal "999.0", policies["free_shipping_threshold"]
  end
end
