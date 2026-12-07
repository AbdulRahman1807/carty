# test/integration/cookie_authentication_test.rb
# frozen_string_literal: true

require "test_helper"

class CookieAuthenticationTest < ActionDispatch::IntegrationTest
  setup do
    @org = Organization.current_store
    @user = User.create!(
      organization: @org,
      email_address: "cookie_shopper_#{SecureRandom.hex(4)}@example.com",
      name: "Cookie Shopper",
      password: "password123",
      role: :customer
    )
  end

  test "login sets HttpOnly carty_auth_token cookie" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json

    assert_response :success
    json = response.parsed_body
    assert json["success"]

    # Verify HttpOnly cookie was set
    auth_cookie = cookies["carty_auth_token"]
    assert auth_cookie.present?, "carty_auth_token cookie must be present on login"

    # Verify cookie details in Set-Cookie header
    set_cookie_header = response.headers["Set-Cookie"].to_s
    assert_includes set_cookie_header, "carty_auth_token="
    assert_includes set_cookie_header.downcase, "httponly"
    assert_includes set_cookie_header.downcase, "samesite=lax"
  end

  test "authenticated request succeeds using cookie alone without Authorization header" do
    # 1. Login to establish cookie
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Make authenticated request to /api/v1/me WITHOUT Authorization header
    get api_v1_me_url, headers: { "Accept" => "application/json" }

    assert_response :success
    json = response.parsed_body
    assert_equal @user.id, (json.dig("data", "id") || json["id"])
  end

  test "logout clears carty_auth_token cookie and emits Clear-Site-Data header" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Logout
    delete api_v1_logout_url, headers: { "Accept" => "application/json" }

    assert_response :success
    assert_includes response.headers["Clear-Site-Data"].to_s, "cookies"
    assert_not_includes response.headers["Clear-Site-Data"].to_s, "storage"
    assert_not_includes response.headers["Clear-Site-Data"].to_s, "cache"
  end

  test "cookie authenticated state-changing request rejects cross-site Sec-Fetch-Site" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Attempt POST with cross-site Sec-Fetch-Site header (simulating CSRF attempt)
    post api_v1_addresses_url,
         params: { address: { full_name: "Attacker Address", address_line_1: "123 Evil St", city: "Nowhere", postal_code: "12345", country: "IN" } },
         headers: { "Sec-Fetch-Site" => "cross-site", "Accept" => "application/json" },
         as: :json

    assert_response :unauthorized
  end

  test "cookie authenticated state-changing request rejects untrusted sibling subdomain even with same-site Sec-Fetch-Site" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Attacker on sibling subdomain (e.g. attacker.cartyshop.store) with Sec-Fetch-Site: same-site
    post api_v1_addresses_url,
         params: { address: { full_name: "Sibling Attacker", address_line_1: "123 Subdomain St", city: "Nowhere", postal_code: "12345", country: "IN" } },
         headers: {
           "Sec-Fetch-Site" => "same-site",
           "Origin" => "https://attacker.cartyshop.store",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Untrusted sibling subdomain must be rejected by Origin verification"
  end

  test "cookie authenticated request rejects cross-site HTML form post lacking custom headers" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Cross-site HTML form submission without custom header and urlencoded content type
    post api_v1_addresses_url,
         params: { "address[full_name]" => "Form Attacker" },
         headers: { "Content-Type" => "application/x-www-form-urlencoded" }

    assert_response :unauthorized, "Cross-site HTML form without X-Requested-With or JSON must be rejected"
  end

  test "cookie authenticated request succeeds from trusted origin" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Valid request from trusted origin
    post api_v1_addresses_url,
         params: { address: { full_name: "Valid User", address_line_1: "456 Main St", city: "Metropolis", state: "Karnataka", postal_code: "560001", country: "IN", phone_number: "9876543210" } },
         headers: {
           "Origin" => "http://localhost:5173",
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :created
  end

  test "cookie authenticated request needs the Origin to match the site's scheme, host and port exactly" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    address = { address: { full_name: "Exact Origin", address_line_1: "1 Main St", city: "Metropolis", state: "Karnataka", postal_code: "560001", country: "IN", phone_number: "9876543210" } }
    post_from = lambda do |origin|
      post api_v1_addresses_url, params: address,
                                 headers: { "Origin" => origin, "X-Requested-With" => "XMLHttpRequest", "Accept" => "application/json" }, as: :json
    end

    own_origin = request.base_url
    host = URI.parse(own_origin).host

    post_from.call("https://#{host}") # another scheme (this host is served over http in tests)
    assert_response :unauthorized
    post_from.call("#{own_origin}:8080") # another port
    assert_response :unauthorized
    post_from.call(own_origin)
    assert_response :created
  end

  test "password change revokes all active cookie-authenticated sessions" do
    # 1. Login
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # 2. Change password
    @user.update!(password: "newpassword456", password_changed_at: 1.second.from_now)

    # 3. Attempt to use old cookie
    get api_v1_me_url, headers: { "Accept" => "application/json" }
    assert_response :unauthorized, "Session established before password change must be rejected"
  end

  test "Bearer header authentication continues to work independently for mobile/API clients" do
    token = session_token_for(@user)

    # Request with Bearer header only (no cookie)
    get api_v1_me_url, headers: { "Authorization" => "Bearer #{token}", "Accept" => "application/json" }

    assert_response :success
    json = response.parsed_body
    assert_equal @user.id, (json.dig("data", "id") || json["id"])
  end

  test "cookie authenticated request rejects opaque Origin null from sandboxed iframes" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    post api_v1_addresses_url,
         params: { address: { full_name: "Null Origin Attacker" } },
         headers: {
           "Origin" => "null",
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Opaque Origin 'null' must be rejected"
  end

  test "cookie authenticated request rejects unexpected or malformed Sec-Fetch-Site values" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    post api_v1_addresses_url,
         params: { address: { full_name: "Malformed Fetch Site Attacker" } },
         headers: {
           "Sec-Fetch-Site" => "attacker-controlled-value",
           "Origin" => "http://localhost:5173",
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Unexpected Sec-Fetch-Site values must be rejected"
  end

  test "cart item mutation rejects cross-origin cookie requests from untrusted origins" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    product = Product.first
    variant = product.variants.first

    post add_api_v1_cart_url,
         params: { product_variant_id: variant.id, quantity: 1 },
         headers: {
           "Sec-Fetch-Site" => "cross-site",
           "Origin" => "https://evil-cross-site.com",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Cart mutations via cookie auth must reject cross-site origins"
  end

  test "cookie authenticated mutation rejects request when Origin and Referer are both missing and Sec-Fetch-Site is not same-origin" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    # Missing Origin, Referer, and Sec-Fetch-Site (e.g. stripped or non-browser client trying to use cookie)
    post api_v1_addresses_url,
         params: { address: { full_name: "Mystery Caller" } },
         headers: {
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Mutations without Origin/Referer and without Sec-Fetch-Site: same-origin must be rejected"
  end

  test "cookie authenticated mutation succeeds when Sec-Fetch-Site explicitly indicates same-origin even if Origin and Referer are omitted" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    post api_v1_addresses_url,
         params: { address: { full_name: "Same Origin User", address_line_1: "789 Origin Blvd", city: "Bengaluru", state: "Karnataka", postal_code: "560002", country: "IN", phone_number: "9876543211" } },
         headers: {
           "Sec-Fetch-Site" => "same-origin",
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :created, "Sec-Fetch-Site: same-origin should be trusted for cookie authentication"
  end

  test "cookie authenticated mutation rejects untrusted Referer header" do
    post api_v1_login_url, params: { identifier: @user.email_address, password: "password123" }, as: :json
    assert_response :success

    post api_v1_addresses_url,
         params: { address: { full_name: "Evil Referer" } },
         headers: {
           "Referer" => "https://attacker.evil.com/phish/checkout.html",
           "X-Requested-With" => "XMLHttpRequest",
           "Accept" => "application/json",
         },
         as: :json

    assert_response :unauthorized, "Untrusted Referer must cause rejection of cookie authentication"
  end
end
