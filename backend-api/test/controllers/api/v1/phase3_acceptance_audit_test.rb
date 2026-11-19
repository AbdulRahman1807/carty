require "test_helper"

class Api::V1::Phase3AcceptanceAuditTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @admin = users(:admin)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    ShippingCalculator.reset_configuration!
  end

  # =========================================================================
  # CHECK 1: MULTI-TENANT ISOLATION
  # =========================================================================

  test "Check 1: cross-organization coupon cannot be used during order creation" do
    other_org = Organization.create!(name: "Second Store", slug: "second-store", is_active: true)
    other_cat = Category.create!(name: "Other Cat", organization: other_org)
    other_product = Product.new(name: "Other Item", organization: other_org, category: other_cat, status: "active")
    other_product.variants.build(name: "Standard", price: 50.0, stock: 10, sku: "OTH-1")
    other_product.save!

    foreign_coupon = Coupon.create!(
      org_id: other_org.id,
      code: "FOREIGN50",
      discount_type: "fixed_amount",
      discount_value: 50.0
    )

    # Customer in @org attempts to use foreign_coupon
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }],
           order: {
             coupon_code: "FOREIGN50",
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
    assert_includes body["error"], "Coupon not found"
    assert_equal 0, CouponRedemption.where(coupon_id: foreign_coupon.id).count
  end

  test "Check 1: preview rejects foreign organization coupon" do
    other_org = Organization.create!(name: "Second Store", slug: "second-store-2", is_active: true)
    Coupon.create!(
      org_id: other_org.id,
      code: "FOREIGNPREVIEW",
      discount_type: "percentage",
      discount_value: 20
    )

    post "/api/v1/orders/preview",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           coupon_code: "FOREIGNPREVIEW",
           shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Coupon not found"
  end

  test "Check 1: code normalization handles leading/trailing whitespace and mixed case" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "MIXEDcase10",
      discount_type: "fixed_amount",
      discount_value: 10.0
    )
    assert_equal "MIXEDCASE10", coupon.code

    post "/api/v1/coupons/validate",
         params: {
           code: "  mixedCASE10  ",
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :success
    body = response.parsed_body
    assert_equal true, body["data"]["valid"]
    assert_equal "MIXEDCASE10", body["data"]["code"]
  end

  # =========================================================================
  # CHECK 2: CONCURRENCY & COUNTER INTEGRITY
  # =========================================================================

  test "Check 2: competing reservations for final redemption correctly serialize" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "FINALSLOT",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 1,
      max_redemptions_per_user: 5
    )

    # First checkout claims slot
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "FINALSLOT",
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

    # Second competing checkout must be rejected
    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "FINALSLOT",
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

    # Active redemptions count matches exact limit
    assert_equal 1, coupon.active_redemptions_count
  end

  test "Check 2: counter changes stay consistent with confirmed redemption records" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "MULTI10",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 5,
      redemptions_count: 0
    )

    redemptions = 3.times.map do
      order = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)
      CouponRedemption.create!(coupon: coupon, order: order, user: @user, discount_amount: 10, status: "reserved")
    end

    # Confirm all 3
    redemptions.each(&:confirm!)
    assert_equal 3, coupon.reload.redemptions_count
    assert_equal 3, coupon.coupon_redemptions.confirmed.count

    # Release 1
    redemptions.first.release!
    assert_equal 2, coupon.reload.redemptions_count
    assert_equal 2, coupon.coupon_redemptions.confirmed.count
  end

  # =========================================================================
  # CHECK 3: PAYMENT LIFECYCLE
  # =========================================================================

  test "Check 3: duplicate client verification is idempotent and does not double-increment counter" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "VERIFYIDEMP",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 10
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "VERIFYIDEMP",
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
      payment_reference: "order_dup_#{SecureRandom.hex(6)}",
      amount: order.total,
      currency: "INR",
      status: "pending"
    )

    razorpay_payment_id = "pay_dup_#{SecureRandom.hex(6)}"
    valid_signature = OpenSSL::HMAC.hexdigest(
      "SHA256",
      FakeRazorpayGateway::KEY_SECRET,
      "#{payment.payment_reference}|#{razorpay_payment_id}"
    )

    params = {
      order_id: order.id,
      razorpay_order_id: payment.payment_reference,
      razorpay_payment_id: razorpay_payment_id,
      razorpay_signature: valid_signature,
    }

    # Call 1
    post "/api/v1/payments/verify", params: params, headers: auth_headers_for(@user), as: :json
    assert_response :success
    assert_equal 1, coupon.reload.redemptions_count
    assert_equal "confirmed", order.reload.coupon_redemption.status

    # Call 2 (Duplicate)
    post "/api/v1/payments/verify", params: params, headers: auth_headers_for(@user), as: :json
    assert_response :success
    # MUST NOT double increment
    assert_equal 1, coupon.reload.redemptions_count
    assert_equal "confirmed", order.reload.coupon_redemption.status
  end

  test "Check 3: out-of-order webhook payment.failed after captured preserves confirmed state" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "OUTOFORDER",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 10
    )

    order = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)
    redemption = CouponRedemption.create!(coupon: coupon, order: order, user: @user, discount_amount: 10, status: "reserved")
    payment = order.payments.create!(
      provider: "razorpay",
      payment_reference: "order_ooo_#{SecureRandom.hex(6)}",
      amount: 100.0,
      currency: "INR",
      status: "pending"
    )

    # Event 1: payment.captured arrives
    captured_payload = {
      "event" => "payment.captured",
      "event_id" => "evt_cap_#{SecureRandom.hex(6)}",
      "payload" => {
        "payment" => {
          "entity" => {
            "id" => "pay_ooo_#{SecureRandom.hex(6)}",
            "order_id" => payment.payment_reference,
            "amount" => 10000,
            "currency" => "INR",
          },
        },
      },
    }.to_json
    sig_1 = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, captured_payload)

    post "/api/v1/payments/webhook", params: captured_payload, headers: { "CONTENT_TYPE" => "application/json", "X-Razorpay-Signature" => sig_1 }
    assert_response :ok
    assert_equal "confirmed", order.reload.status
    assert_equal "confirmed", redemption.reload.status
    assert_equal 1, coupon.reload.redemptions_count

    # Event 2: delayed payment.failed arrives out-of-order
    failed_payload = {
      "event" => "payment.failed",
      "event_id" => "evt_fail_#{SecureRandom.hex(6)}",
      "payload" => {
        "payment" => {
          "entity" => {
            "id" => "pay_ooo_#{SecureRandom.hex(6)}",
            "order_id" => payment.payment_reference,
            "amount" => 10000,
            "currency" => "INR",
            "error_description" => "Delayed failure notice",
          },
        },
      },
    }.to_json
    sig_2 = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, failed_payload)

    post "/api/v1/payments/webhook", params: failed_payload, headers: { "CONTENT_TYPE" => "application/json", "X-Razorpay-Signature" => sig_2 }
    assert_response :ok

    # Invariant preserved: Order and redemption remain confirmed
    assert_equal "confirmed", order.reload.status
    assert_equal "confirmed", redemption.reload.status
    assert_equal 1, coupon.reload.redemptions_count
  end

  test "Check 3: late payment after inventory release flags review and does not confirm released redemption" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "LATELUCK",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 1
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "LATELUCK",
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
      payment_reference: "order_late_#{SecureRandom.hex(6)}",
      amount: order.total,
      currency: "INR",
      status: "pending"
    )

    # Order expires or is cancelled before payment reaches server
    order.expire!
    assert order.inventory_released?
    assert_equal "released", order.coupon_redemption.status

    # Now late payment verification arrives
    razorpay_payment_id = "pay_late_#{SecureRandom.hex(6)}"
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
    body = response.parsed_body
    assert_equal true, body["data"]["requires_review"]
    assert_equal "payment_requires_review", order.reload.status
    # Redemption MUST remain released (cannot resurrect or consume quota)
    assert_equal "released", order.coupon_redemption.status
    assert_equal 0, coupon.reload.redemptions_count
  end

  test "Check 3: coupon disabled after order creation honors existing reservation during payment verification" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "DEACTIVATEAFTER",
      discount_type: "percentage",
      discount_value: 20,
      is_active: true
    )

    post "/api/v1/orders",
         params: {
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
           order: {
             coupon_code: "DEACTIVATEAFTER",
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
      payment_reference: "order_deact_#{SecureRandom.hex(6)}",
      amount: order.total,
      currency: "INR",
      status: "pending"
    )

    # Admin deactivates coupon while payment is pending
    coupon.update!(is_active: false)

    # Customer completes payment
    razorpay_payment_id = "pay_deact_#{SecureRandom.hex(6)}"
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
    assert_equal "confirmed", order.reload.status
    assert_equal "confirmed", order.coupon_redemption.status
    assert_equal 1, coupon.reload.redemptions_count
  end

  test "Check 3: repeated cancellation and expiration is strictly idempotent" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "REPEATEXP",
      discount_type: "fixed_amount",
      discount_value: 10.0,
      max_redemptions: 1
    )

    order = Order.create!(org_id: @org.id, user: @user, shipping_address: "{}", coupon: coupon)
    redemption = CouponRedemption.create!(coupon: coupon, order: order, user: @user, discount_amount: 10, status: "reserved")

    assert_equal 1, coupon.active_redemptions_count

    # First expiration
    assert order.expire!
    assert_equal "released", redemption.reload.status
    assert_equal 0, coupon.active_redemptions_count

    # Repeated calls must not raise or alter state
    assert_not order.expire!
    assert_not order.release_inventory!
    assert_equal "released", redemption.reload.status
    assert_equal 0, coupon.active_redemptions_count
  end

  test "Check 3: failed payment followed by retry preserves reservation and succeeds on retry" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "RETRYME",
      discount_type: "fixed_amount",
      discount_value: 10.0
    )

    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }.to_json,
      coupon: coupon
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
    redemption = CouponRedemption.create!(coupon: coupon, order: order, user: @user, discount_amount: 10, status: "reserved")

    # Payment 1 fails
    payment_1 = order.payments.create!(provider: "razorpay", payment_reference: "order_f1_#{SecureRandom.hex(4)}", amount: 50.0, currency: "INR", status: "pending")
    payment_1.mark_failed!("Insufficient funds")

    # Order remains pending and redemption remains reserved
    assert_equal "pending", order.reload.status
    assert_equal "reserved", redemption.reload.status

    # Customer retries: create_order generates new payment record
    post "/api/v1/payments/create_order", params: { order_id: order.id }, headers: auth_headers_for(@user), as: :json
    assert_response :created
    body = response.parsed_body
    new_gateway_order_id = body["data"]["razorpay_order_id"]
    assert_not_equal payment_1.payment_reference, new_gateway_order_id

    # Payment 2 succeeds
    razorpay_payment_id = "pay_r2_#{SecureRandom.hex(6)}"
    sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::KEY_SECRET, "#{new_gateway_order_id}|#{razorpay_payment_id}")

    post "/api/v1/payments/verify",
         params: {
           order_id: order.id,
           razorpay_order_id: new_gateway_order_id,
           razorpay_payment_id: razorpay_payment_id,
           razorpay_signature: sig,
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :success
    assert_equal "confirmed", order.reload.status
    assert_equal "confirmed", redemption.reload.status
    assert_equal 1, coupon.reload.redemptions_count
  end

  # =========================================================================
  # CHECK 4: DISCOUNT CALCULATION ACCURACY & INVARIANCE
  # =========================================================================

  test "Check 4: subtotal and tax calculation hierarchy with clamped discount" do
    Coupon.create!(
      org_id: @org.id,
      code: "HALFPRICE",
      discount_type: "percentage",
      discount_value: 50,
      max_discount: 100.0
    )

    # 2 shirts @ 29.99 = 59.98
    result = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 2 }],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      coupon_code: "HALFPRICE",
      user: @user,
      organization: @org
    )

    subtotal = 59.98
    discount = (59.98 * 0.50).round(2) # 29.99
    net_goods = subtotal - discount # 29.99
    shipping = 50.0
    # GST-inclusive: GST is contained in discounted goods and in shipping, not added on top
    tax = (inclusive_gst(net_goods) + inclusive_gst(shipping)).round(2) # 4.57 + 7.63
    expected_total = (net_goods + shipping).round(2) # 79.99

    assert_equal subtotal, result[:subtotal]
    assert_equal discount, result[:discount]
    assert_equal tax, result[:tax]
    assert_equal shipping, result[:shipping_fee]
    assert_equal expected_total, result[:total]
  end

  test "Check 4: category restriction ignores items outside category for subtotal and discount" do
    books_cat = Category.create!(name: "Books", organization: @org)
    book_prod = Product.new(name: "Ruby Book", organization: @org, category: books_cat, status: "active")
    book_variant = book_prod.variants.build(name: "Hardcover", price: 500.0, stock: 10, sku: "BK-1")
    book_prod.save!

    clothing_coupon = Coupon.create!(
      org_id: @org.id,
      code: "CLOTHINGONLY",
      discount_type: "percentage",
      discount_value: 20,
      category: categories(:clothing),
      min_subtotal: 50.0 # Requires 50.0 in clothing
    )

    # 1 shirt @ 29.99 (clothing, < 50) + 1 book @ 500 (books)
    # Total cart = 529.99, but clothing is only 29.99
    result = CouponValidator.validate(
      coupon: clothing_coupon,
      items_breakdown: [
        { product_id: @product.id, product_variant_id: @variant.id, price: 29.99, quantity: 1, total: 29.99 },
        { product_id: book_prod.id, product_variant_id: book_variant.id, price: 500.0, quantity: 1, total: 500.0 },
      ],
      user: @user,
      organization: @org
    )

    # Must fail because eligible subtotal (29.99) < min_subtotal (50.0)
    assert_not result.valid?
    assert_equal :minimum_not_met, result.error_code

    # If clothing has 2 shirts @ 29.99 = 59.98 (>= 50), it passes and only discounts clothing
    result_2 = CouponValidator.validate(
      coupon: clothing_coupon,
      items_breakdown: [
        { product_id: @product.id, product_variant_id: @variant.id, price: 29.99, quantity: 2, total: 59.98 },
        { product_id: book_prod.id, product_variant_id: book_variant.id, price: 500.0, quantity: 1, total: 500.0 },
      ],
      user: @user,
      organization: @org
    )

    assert result_2.valid?
    assert_equal 59.98, result_2.eligible_subtotal.to_f
    # 20% of 59.98 = 12.00 (NOT 20% of 559.98)
    assert_equal 12.00, result_2.discount_amount.to_f
  end
end
