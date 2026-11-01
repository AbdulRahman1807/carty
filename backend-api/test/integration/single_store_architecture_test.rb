# frozen_string_literal: true

require "test_helper"

class SingleStoreArchitectureTest < ActionDispatch::IntegrationTest
  setup do
    @store = Organization.current_store
    @admin = User.create!(
      name: "Store Admin",
      email_address: "admin@store.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :admin,
      organization: @store,
      email_verified_at: Time.current
    )
    @customer = User.create!(
      name: "Store Customer",
      email_address: "customer@store.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :customer,
      organization: @store,
      email_verified_at: Time.current
    )

    @category = Category.create!(name: "Test Apparel", organization: @store, is_active: true)
    @product = Product.new(
      name: "Heritage Hoodie",
      description: "Warm cotton hoodie",
      organization: @store,
      category: @category,
      status: "active"
    )
    @variant = @product.variants.build(
      sku: "HOODIE-M",
      name: "Medium Navy",
      price: BigDecimal("49.99"),
      stock: 25
    )
    @product.save!
  end

  def token_headers_for(user)
    token = JsonWebToken.encode(user_id: user.id, org_id: user.org_id, role: user.role)
    { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }
  end

  # =========================================================================
  # 1. AUTHENTICATION & AUTHORIZATION
  # =========================================================================

  test "customer registration and login work without tenant headers or slugs" do
    new_email = "new_customer_#{SecureRandom.hex(4)}@store.test"

    # Register
    post "/api/v1/signup",
         params: {
           user: {
             email_address: new_email,
             password: "Password123!",
             password_confirmation: "Password123!",
             name: "Jane Shopper"
           }
         }.to_json,
         headers: { "Content-Type" => "application/json" }

    assert_response :created
    json = JSON.parse(response.body)
    assert json["token"].present?
    assert_equal new_email, json["user"]["email"]
    assert_equal "customer", json["user"]["role"]

    # Login without tenant header
    post "/api/v1/login",
         params: { email_address: new_email, password: "Password123!" }.to_json,
         headers: { "Content-Type" => "application/json" }

    assert_response :ok
    login_json = JSON.parse(response.body)
    assert login_json["token"].present?
    assert_equal new_email, login_json["user"]["email"]
  end

  test "administrator login and authorization succeed without tenant headers" do
    post "/api/v1/login",
         params: { email_address: @admin.email_address, password: "Password123!" }.to_json,
         headers: { "Content-Type" => "application/json" }

    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal "admin", json["user"]["role"]

    # Access admin endpoint
    get "/api/v1/admin/storefront/config", headers: token_headers_for(@admin)
    assert_response :ok
  end

  test "invalid credentials and expired sessions are rejected" do
    # Invalid password
    post "/api/v1/login",
         params: { email_address: @customer.email_address, password: "WrongPassword!" }.to_json,
         headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized

    # Expired token
    expired_token = JsonWebToken.encode({ user_id: @customer.id, org_id: @store.id, role: "customer" }, 1.hour.ago)
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{expired_token}" }
    assert_response :unauthorized
  end

  test "customer access to administrative endpoints is strictly rejected" do
    # Customer attempts to view admin storefront configuration
    get "/api/v1/admin/storefront/config", headers: token_headers_for(@customer)
    assert_response :forbidden

    # Customer attempts to update storefront configuration
    patch "/api/v1/admin/storefront/config",
          params: { storefront_config: { store_name: "Hacked Store" } }.to_json,
          headers: token_headers_for(@customer)
    assert_response :forbidden
  end

  # =========================================================================
  # 2. CATALOG & ADMINISTRATION
  # =========================================================================

  test "product listing, search, filtering, and detail work cleanly" do
    # Public catalog index
    get "/api/v1/products"
    assert_response :ok
    json = JSON.parse(response.body)
    items = json.dig("data", "data") || json["data"]
    assert items.any? { |p| p["name"] == "Heritage Hoodie" }

    # Product detail
    get "/api/v1/products/#{@product.id}"
    assert_response :ok
    product_json = JSON.parse(response.body)["data"]
    assert_equal "Heritage Hoodie", product_json["name"]
    assert_equal 1, product_json["variants"].length

    # Autocomplete search
    get "/api/v1/products/autocomplete?q=Heritage"
    assert_response :ok
    auto_json = JSON.parse(response.body)["data"]
    assert auto_json.any? { |p| p["name"] == "Heritage Hoodie" }
  end

  test "admin can create and update products" do
    # Create product
    product_params = {
      product: {
        name: "Vintage Denim Jacket",
        description: "Classic blue denim",
        category_id: @category.id,
        status: "active",
        variants_attributes: [
          { sku: "DENIM-L", name: "Large Blue", price: 89.99, stock: 15 }
        ]
      }
    }

    post "/api/v1/products", params: product_params.to_json, headers: token_headers_for(@admin)
    assert_response :created
    created_id = JSON.parse(response.body)["data"]["id"]

    # Update product
    patch "/api/v1/products/#{created_id}",
          params: { product: { name: "Vintage Denim Jacket - Distressed" } }.to_json,
          headers: token_headers_for(@admin)
    assert_response :ok
    assert_equal "Vintage Denim Jacket - Distressed", JSON.parse(response.body)["data"]["name"]
  end

  test "store configuration and theme settings are configurable and readable" do
    # Public storefront config
    get "/api/v1/storefront/config"
    assert_response :ok
    config = JSON.parse(response.body)["data"]["storefront_config"]
    assert config["store_name"].present?

    # Admin updates theme and colors without touching application code
    update_params = {
      storefront_config: {
        store_name: "Artisan Leather Co.",
        tagline: "Handcrafted Luxury Goods",
        theme: "minimal",
        colors: {
          primary: "#1A365D",
          secondary: "#2B6CB0",
          accent: "#D69E2E"
        }
      }
    }

    patch "/api/v1/admin/storefront/config", params: update_params.to_json, headers: token_headers_for(@admin)
    assert_response :ok
    updated = JSON.parse(response.body)["data"]["storefront_config"]
    assert_equal "Artisan Leather Co.", updated["store_name"]
    assert_equal "Handcrafted Luxury Goods", updated["tagline"]
    assert_equal "#1a365d", updated.dig("colors", "primary")
  end

  # =========================================================================
  # 3. CHECKOUT, PAYMENTS & WEBHOOKS
  # =========================================================================

  test "checkout, order snapshots, and razorpay payment initialization work" do
    # 1. Add item to cart
    post "/api/v1/cart/add",
         params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }.to_json,
         headers: token_headers_for(@customer)
    assert_response :ok

    # 2. Create order from checkout
    order = @customer.orders.create!(
      organization: @store,
      status: "pending",
      payment_status: "unpaid",
      subtotal: @variant.price * 2,
      tax: BigDecimal("0.00"),
      shipping_fee: BigDecimal("0.00"),
      total: @variant.price * 2,
      payment_method: "razorpay"
    )
    item = order.order_items.create!(
      product: @product,
      product_variant: @variant,
      quantity: 2,
      price: @variant.price,
      total: @variant.price * 2,
      product_name: @product.name
    )

    # Order item snapshot preserved
    assert_equal "Heritage Hoodie", item.product_name
    assert_equal @variant.price, item.price

    # 3. Create payment order
    post "/api/v1/payments/create_order",
         params: { order_id: order.id }.to_json,
         headers: token_headers_for(@customer)

    assert_response :created
    pay_json = JSON.parse(response.body)["data"]
    assert pay_json["razorpay_order_id"].present?
    assert_equal (order.total * 100).to_i, pay_json["amount"]
  end

  test "webhook signature verification enforces authenticity and duplicate events are idempotent" do
    order = @customer.orders.create!(
      organization: @store,
      status: "pending",
      payment_status: "unpaid",
      subtotal: BigDecimal("100.00"),
      tax: BigDecimal("0.00"),
      shipping_fee: BigDecimal("0.00"),
      total: BigDecimal("100.00"),
      payment_method: "razorpay"
    )
    payment = order.payments.create!(
      provider: "razorpay",
      payment_reference: "order_wh_single_test_1",
      amount: BigDecimal("100.00"),
      currency: "INR",
      status: "pending"
    )

    wh_secret = ENV["RAZORPAY_WEBHOOK_SECRET"] || "test_webhook_secret"
    payload = {
      "event" => "payment.captured",
      "event_id" => "evt_single_store_#{SecureRandom.hex(6)}",
      "payload" => {
        "payment" => {
          "entity" => {
            "id" => "pay_single_store_1",
            "order_id" => "order_wh_single_test_1",
            "amount" => 10000,
            "currency" => "INR",
            "status" => "captured"
          }
        }
      }
    }.to_json

    # 1. Invalid signature is rejected with 401
    post "/api/v1/payments/webhook",
         params: payload,
         headers: { "X-Razorpay-Signature" => "forged_signature_xyz", "Content-Type" => "application/json" }
    assert_response :unauthorized

    # 2. Valid signature succeeds and confirms order
    valid_sig = OpenSSL::HMAC.hexdigest("SHA256", wh_secret, payload)
    post "/api/v1/payments/webhook",
         params: payload,
         headers: { "X-Razorpay-Signature" => valid_sig, "Content-Type" => "application/json" }
    assert_response :ok
    assert_equal "confirmed", order.reload.status
    assert_equal "paid", order.payment_status

    # 3. Duplicate webhook with same event_id is idempotent
    post "/api/v1/payments/webhook",
         params: payload,
         headers: { "X-Razorpay-Signature" => valid_sig, "Content-Type" => "application/json" }
    assert_response :ok
    assert_equal "already_processed", JSON.parse(response.body)["status"]
  end

  # =========================================================================
  # 4. ORDER LIFECYCLE
  # =========================================================================

  test "complete order lifecycle: customer view, admin transitions, returns" do
    order = @customer.orders.new(
      organization: @store,
      status: "confirmed",
      payment_status: "paid",
      subtotal: BigDecimal("49.99"),
      tax: BigDecimal("0.00"),
      shipping_fee: BigDecimal("0.00"),
      total: BigDecimal("49.99"),
      payment_method: "razorpay"
    )
    order_item = order.order_items.build(
      product: @product,
      product_variant: @variant,
      quantity: 1,
      price: BigDecimal("49.99"),
      total: BigDecimal("49.99"),
      product_name: @product.name
    )
    order.save!

    # 1. Customer order history
    get "/api/v1/orders", headers: token_headers_for(@customer)
    assert_response :ok
    orders_list = JSON.parse(response.body)["data"]["data"]
    assert orders_list.any? { |o| o["id"] == order.id }

    # 2. Admin advances to processing
    patch "/api/v1/orders/#{order.id}/processing", headers: token_headers_for(@admin)
    assert_response :ok
    assert_equal "processing", order.reload.status

    # 3. Admin ships order
    patch "/api/v1/orders/#{order.id}/ship",
          params: { carrier_name: "BlueDart", tracking_number: "BD12345678" }.to_json,
          headers: token_headers_for(@admin)
    assert_response :ok
    assert_equal "shipped", order.reload.status

    # 4. Admin marks delivered
    patch "/api/v1/orders/#{order.id}/deliver", headers: token_headers_for(@admin)
    assert_response :ok
    assert_equal "delivered", order.reload.status

    # 5. Customer creates return request
    post "/api/v1/order_returns",
         params: {
           order_id: order.id,
           reason: "defective",
           comments: "Zipper is stuck",
           items: [{ order_item_id: order_item.id, quantity: 1, condition: "unopened" }]
         }.to_json,
         headers: token_headers_for(@customer)
    assert_response :created
    return_id = JSON.parse(response.body)["data"]["id"]

    # 6. Admin approves return request
    patch "/api/v1/order_returns/#{return_id}/approve", headers: token_headers_for(@admin)
    assert_response :ok
    assert_equal "approved", OrderReturn.find(return_id).status
  end

  # =========================================================================
  # 5. CONFIGURATION & DEPLOYMENT SAFETY
  # =========================================================================

  test "removed merchant onboarding route returns 404 Not Found" do
    post "/api/v1/merchants/signup",
         params: { store_name: "Illegal SaaS Store" }.to_json,
         headers: { "Content-Type" => "application/json" }

    # Removed route produces routing error / 404
    assert_response :not_found
  end

  test "deployment resolves current store dynamically from environment" do
    store = Organization.current_store
    assert store.present?
    assert_equal "carty", store.slug
    assert_equal "Carty", store.name
    assert store.published?
  end

  # =========================================================================
  # 6. ADMIN PANEL DATA INTEGRITY & AUTHORIZATION BOUNDARIES (AUDIT REGRESSION)
  # =========================================================================

  test "orders index returns authoritative meta metrics with revenue exclusively from paid orders" do
    _order_pending = @customer.orders.create!(
      organization: @store,
      status: "pending",
      payment_status: "unpaid",
      subtotal: BigDecimal("100.00"),
      tax: BigDecimal("18.00"),
      shipping_fee: BigDecimal("0.00"),
      total: BigDecimal("118.00"),
      payment_method: "razorpay"
    )

    order_paid_confirmed = @customer.orders.create!(
      organization: @store,
      status: "confirmed",
      payment_status: "paid",
      subtotal: BigDecimal("50.00"),
      tax: BigDecimal("9.00"),
      shipping_fee: BigDecimal("50.00"),
      total: BigDecimal("109.00"),
      payment_method: "razorpay"
    )

    order_delivered = @customer.orders.create!(
      organization: @store,
      status: "delivered",
      payment_status: "paid",
      subtotal: BigDecimal("75.00"),
      tax: BigDecimal("13.50"),
      shipping_fee: BigDecimal("0.00"),
      total: BigDecimal("88.50"),
      payment_method: "razorpay"
    )

    get "/api/v1/orders", headers: token_headers_for(@admin)
    assert_response :ok

    json = JSON.parse(response.body)
    meta = json.dig("data", "meta") || json["meta"]
    assert_not_nil meta

    # Revenue must only sum paid orders (109.00 + 88.50 = 197.50), NOT unpaid (118.00)
    expected_paid_revenue = (order_paid_confirmed.total + order_delivered.total).to_f
    assert_in_delta expected_paid_revenue, meta["total_revenue"], 0.01

    assert meta["pending_count"] >= 1
    assert meta["completed_count"] >= 1
    assert meta["total_count"] >= 3
  end

  test "unverified store admin can read storefront config and save draft, but cannot publish" do
    unverified_admin = User.create!(
      name: "Unverified Admin",
      email_address: "unverified_admin_#{SecureRandom.hex(4)}@store.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :admin,
      organization: @store,
      email_verified_at: nil
    )

    # 1. Read storefront config succeeds
    get "/api/v1/admin/storefront/config", headers: token_headers_for(unverified_admin)
    assert_response :ok

    # 2. Saving draft configuration succeeds
    patch "/api/v1/admin/storefront/config",
          params: { storefront_config: { tagline: "Draft Tagline" } }.to_json,
          headers: token_headers_for(unverified_admin)
    assert_response :ok
    assert_equal "Draft Tagline", JSON.parse(response.body)["data"]["storefront_config"]["tagline"]

    # 3. Publishing fails with 403 Forbidden because email is unverified
    post "/api/v1/admin/storefront/publish", headers: token_headers_for(unverified_admin)
    assert_response :forbidden
    assert_match(/email verification required/i, JSON.parse(response.body)["error"])

    # 4. Once email is verified, publishing fails if statutory legal disclosures are missing (LEGAL-01)
    unverified_admin.update!(email_verified_at: Time.current)
    post "/api/v1/admin/storefront/publish", headers: token_headers_for(unverified_admin)
    assert_response :unprocessable_entity
    assert_match(/merchant legal disclosures required/i, JSON.parse(response.body)["error"])
    assert_includes JSON.parse(response.body)["missing_fields"], "registered_address"

    # 5. Configuring statutory legal details allows successful publication
    patch "/api/v1/admin/storefront/config",
          params: {
            storefront_config: {
              contact: { email: "contact@store.test", address: "123 Commerce St, Mumbai 400001, India", phone: "+91 98765 43210" },
              legal: {
                legal_entity_name: "Carty Retail Private Limited",
                entity_structure: "private_limited_company",
                registration_number: "U74999MH2023PTC123456",
                gstin: "27AAPFU0955K1ZV",
                registered_address: "123 Commerce St, Mumbai 400001, India",
                customer_support_email: "support@store.test",
                grievance_officer: {
                  name: "Rajesh Kumar",
                  designation: "Consumer Grievance Redressal Officer",
                  email: "grievance@store.test",
                  address: "123 Commerce St, Mumbai 400001, India"
                }
              }
            }
          }.to_json,
          headers: token_headers_for(unverified_admin)
    assert_response :ok

    post "/api/v1/admin/storefront/publish", headers: token_headers_for(unverified_admin)
    assert_response :ok
  end

  test "unverified store admin can read payment config status but cannot create or rotate credentials" do
    unverified_admin = User.create!(
      name: "Unverified Admin 2",
      email_address: "unverified_admin2_#{SecureRandom.hex(4)}@store.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :admin,
      organization: @store,
      email_verified_at: nil
    )

    # 1. Read payment config status succeeds (returns 200 without leaking secrets)
    get "/api/v1/payment_config", headers: token_headers_for(unverified_admin)
    assert_response :ok
    json = JSON.parse(response.body)["data"]
    assert_equal "razorpay", json["provider"]

    # 2. Creating payment config is forbidden without email verification
    post "/api/v1/payment_config",
         params: { key_id: "rzp_test_123", key_secret: "secret123", webhook_secret: "wh_sec_123" }.to_json,
         headers: token_headers_for(unverified_admin)
    assert_response :forbidden
    assert_match(/email verification required/i, JSON.parse(response.body)["error"])

    # 3. Once email is verified, test-mode payment credentials can be configured
    unverified_admin.update!(email_verified_at: Time.current)
    post "/api/v1/payment_config",
         params: { key_id: "rzp_test_valid123", key_secret: "secret123", webhook_secret: "wh_sec_123" }.to_json,
         headers: token_headers_for(unverified_admin)
    assert_response :created

    # 4. Enabling live production credentials fails if statutory legal disclosures are missing
    post "/api/v1/payment_config",
         params: { key_id: "rzp_live_production999", key_secret: "secret123", webhook_secret: "wh_sec_123", environment: "production" }.to_json,
         headers: token_headers_for(unverified_admin)
    assert_response :unprocessable_entity
    assert_match(/merchant legal disclosures/i, JSON.parse(response.body)["error"].to_s)
  end

  test "foreign store admin cannot access or manage another store's storefront, orders, or payment configs" do
    foreign_store = Organization.create!(name: "Foreign Store", slug: "foreign-store-#{SecureRandom.hex(4)}", status: "published", is_active: true)
    foreign_admin = User.create!(
      name: "Foreign Admin",
      email_address: "foreign_admin_#{SecureRandom.hex(4)}@store.test",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: :admin,
      organization: foreign_store,
      email_verified_at: Time.current
    )

    # Storefront config for @store is forbidden to foreign admin
    get "/api/v1/admin/storefront/config", headers: token_headers_for(foreign_admin)
    assert_response :forbidden

    # Foreign admin accessing orders sees only their own store's orders (zero from @store)
    get "/api/v1/orders", headers: token_headers_for(foreign_admin)
    assert_response :ok
    assert_equal 0, JSON.parse(response.body)["data"]["meta"]["total_count"]
  end

  test "product blueprint serializes image_url and falls back when no ActiveStorage blobs are attached" do
    test_url = "https://images.unsplash.com/photo-test-product"
    product_with_url = Product.new(
      name: "Unsplash Image Product",
      description: "Has external image url but no attachment",
      organization: @store,
      category: @category,
      status: "active",
      image_url: test_url
    )
    product_with_url.variants.build(
      sku: "TEST-URL-SKU",
      name: "Default",
      price: BigDecimal("29.99"),
      stock: 10
    )
    product_with_url.save!

    rendered = ProductBlueprint.render_as_json(product_with_url)
    assert_equal test_url, rendered["image_url"]
    assert_equal 1, rendered["images"].length
    assert_equal test_url, rendered["images"][0]["url"]
  end
end
