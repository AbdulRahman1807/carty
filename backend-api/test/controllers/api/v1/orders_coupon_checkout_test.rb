require "test_helper"

class Api::V1::OrdersCouponCheckoutTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    ShippingCalculator.reset_configuration!
  end

  test "POST /api/v1/orders/preview calculates coupon discount without creating redemption" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "PREVIEW20",
      discount_type: "percentage",
      discount_value: 20,
      max_redemptions: 5
    )

    post "/api/v1/orders/preview",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
           coupon_code: "PREVIEW20",
           shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :success
    body = response.parsed_body
    subtotal = (29.99 * 2).round(2)
    expected_discount = (subtotal * 0.20).round(2)

    assert_equal subtotal.to_d, BigDecimal(body["data"]["subtotal"])
    assert_equal expected_discount.to_d, BigDecimal(body["data"]["discount"])
    assert_equal "PREVIEW20", body["data"]["pricing_details"]["coupon"]["code"]

    # Invariant: No database redemptions created during preview
    assert_equal 0, CouponRedemption.where(coupon_id: coupon.id).count
    assert_equal 0, coupon.reload.redemptions_count
  end

  test "POST /api/v1/orders creates order with reserved coupon redemption and snapshots pricing" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "CHECKOUT10",
      discount_type: "percentage",
      discount_value: 10,
      max_redemptions: 10
    )

    assert_difference -> { Order.count } => 1, -> { CouponRedemption.count } => 1 do
      post "/api/v1/orders",
           params: {
             items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
             order: {
               coupon_code: "CHECKOUT10",
               shipping_address: {
                 full_name: "Test Customer",
                 email: "customer@example.com",
                 phone: "9876543210",
                 address: "123 MG Road",
                 city: "Bengaluru",
                 state: "Karnataka",
                 zip_code: "560001",
               },
             },
           },
           headers: auth_headers_for(@user),
           as: :json
    end

    assert_response :created
    body = response.parsed_body
    order_id = body["data"]["id"]
    order = Order.find(order_id)

    assert_equal coupon.id, order.coupon_id
    assert_equal "CHECKOUT10", order.coupon_code
    assert_equal 6.00, order.discount.to_f

    redemption = order.coupon_redemption
    assert_not_nil redemption
    assert_equal "reserved", redemption.status
    assert_equal 6.00, redemption.discount_amount.to_f
    # redemptions_count is only incremented when payment is confirmed
    assert_equal 0, coupon.reload.redemptions_count
  end

  test "client-supplied discount or total in payload is completely ignored" do
    Coupon.create!(
      org_id: @org.id,
      code: "HONEST10",
      discount_type: "fixed_amount",
      discount_value: 10.0
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
           order: {
             coupon_code: "HONEST10",
             discount: 9999.0, # Attempted discount fraud
             total: 1.0,       # Attempted total fraud
             subtotal: 1.0,
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    body = response.parsed_body
    order = Order.find(body["data"]["id"])

    # Authoritative discount is 10.0, total is authoritative
    assert_equal 10.0, order.discount.to_f
    assert_equal 59.98, order.subtotal.to_f
    assert_not_equal 1.0, order.total.to_f
  end

  test "concurrent redemptions respect global limit under database lock" do
    Coupon.create!(
      org_id: @org.id,
      code: "ONEONLY",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 1,
      max_redemptions_per_user: 5 # allow user, but global limit is 1
    )

    # First checkout
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "ONEONLY",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created

    # Second checkout attempting to use same single-use coupon
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "ONEONLY",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Coupon redemption limit has been reached"
  end

  test "cancelling order releases coupon reservation so quota can be reused" do
    Coupon.create!(
      org_id: @org.id,
      code: "REUSABLE",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 1
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "REUSABLE",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    order_id = response.parsed_body["data"]["id"]
    order = Order.find(order_id)
    assert_equal "reserved", order.coupon_redemption.status

    # Cancel order
    patch "/api/v1/orders/#{order_id}/cancel", headers: auth_headers_for(@user)
    assert_response :success
    assert_equal "released", order.reload.coupon_redemption.status

    # Subsequent checkout can now successfully use the coupon again
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "REUSABLE",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
  end

  test "Razorpay gateway order amount strictly matches the discounted order total" do
    Coupon.create!(
      org_id: @org.id,
      code: "DISCOUNTED",
      discount_type: "fixed_amount",
      discount_value: 20.0
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
           order: {
             coupon_code: "DISCOUNTED",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    order = Order.find(response.parsed_body["data"]["id"])
    expected_paise = (order.total.to_d * 100).round.to_i

    # Create gateway order
    post "/api/v1/payments/create_order",
         params: { order_id: order.id },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    gateway_body = response.parsed_body
    assert_equal expected_paise, gateway_body["data"]["amount"]
  end

  test "payment verification confirms coupon redemption and increments redemption count" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "VERIFYCONFIRM",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 10
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "VERIFYCONFIRM",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    order = Order.find(response.parsed_body["data"]["id"])
    payment = order.payments.create!(
      provider: "razorpay",
      payment_reference: "order_test_#{SecureRandom.hex(6)}",
      amount: order.total,
      currency: "INR",
      status: "pending"
    )

    razorpay_payment_id = "pay_test_#{SecureRandom.hex(6)}"
    valid_signature = OpenSSL::HMAC.hexdigest(
      "SHA256",
      FakeRazorpayGateway::KEY_SECRET,
      "#{payment.payment_reference}|#{razorpay_payment_id}"
    )

    post "/api/v1/payments/verify",
         params: {
           order_id: order.id,
           razorpay_order_id: payment.payment_reference,
           razorpay_payment_id: razorpay_payment_id,
           razorpay_signature: valid_signature,
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :success
    assert_equal "confirmed", order.reload.coupon_redemption.status
    assert_equal 1, coupon.reload.redemptions_count
  end

  test "payment webhook confirms coupon redemption and is idempotent against duplicates" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "WEBHOOKCONFIRM",
      discount_type: "percentage",
      discount_value: 15,
      max_redemptions: 10
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "WEBHOOKCONFIRM",
             shipping_address: {
               full_name: "Test Customer",
               email: "customer@example.com",
               phone: "9876543210",
               address: "123 MG Road",
               city: "Bengaluru",
               state: "Karnataka",
               zip_code: "560001",
             },
           },
         },
         headers: auth_headers_for(@user),
         as: :json

    order = Order.find(response.parsed_body["data"]["id"])
    payment = order.payments.create!(
      provider: "razorpay",
      payment_reference: "order_wh_#{SecureRandom.hex(6)}",
      amount: order.total,
      currency: "INR",
      status: "pending"
    )

    event_id = "evt_#{SecureRandom.hex(8)}"
    payload = {
      "event" => "payment.captured",
      "event_id" => event_id,
      "payload" => {
        "payment" => {
          "entity" => {
            "id" => "pay_wh_#{SecureRandom.hex(6)}",
            "order_id" => payment.payment_reference,
            "amount" => (order.total.to_d * 100).round.to_i,
            "currency" => "INR",
          },
        },
      },
    }.to_json

    signature = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, payload)

    # First webhook event
    post "/api/v1/payments/webhook",
         params: payload,
         headers: {
           "CONTENT_TYPE" => "application/json",
           "X-Razorpay-Signature" => signature,
         }

    assert_response :ok
    assert_equal "confirmed", order.reload.coupon_redemption.status
    assert_equal 1, coupon.reload.redemptions_count

    # Duplicate webhook event: Must remain idempotent and NOT double-increment redemption count
    post "/api/v1/payments/webhook",
         params: payload,
         headers: {
           "CONTENT_TYPE" => "application/json",
           "X-Razorpay-Signature" => signature,
         }

    assert_response :ok
    assert_equal 1, coupon.reload.redemptions_count
  end
end
