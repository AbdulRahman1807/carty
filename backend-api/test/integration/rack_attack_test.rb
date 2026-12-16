require "test_helper"

class RackAttackTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  setup do
    # Throttles count in fixed windows (Rack::Attack keys on now / period), so requests that
    # straddle a window boundary would reset the count. A frozen clock keeps each test in one window.
    freeze_time
    Rack::Attack.enabled = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    Rack::Attack.reset!
    @user = users(:customer)
    @admin = users(:admin)
    @org = organizations(:default)
  end

  teardown do
    Rack::Attack.reset!
    Rack::Attack.enabled = false
    travel_back
  end

  test "Requirement 1 & C: requests below limit succeed and exceeding limit returns structured 429" do
    limit = 10 # login/ip limit

    # Requests 1..10 do not trigger rate limiting
    limit.times do |i|
      post api_v1_login_url, params: {
        email: "test_ip_#{i}@example.com",
        password: "wrong_password",
      }, headers: { "REMOTE_ADDR" => "198.51.100.1" }, as: :json

      assert_not_equal 429, response.status, "Request #{i + 1} should not be rate limited"
    end

    # Request 11 exceeds the IP limit
    post api_v1_login_url, params: {
      email: "test_ip_exceeded@example.com",
      password: "wrong_password",
    }, headers: { "REMOTE_ADDR" => "198.51.100.1" }, as: :json

    assert_response :too_many_requests
    assert_equal "application/json; charset=utf-8", response.headers["Content-Type"]
    assert response.headers["Retry-After"].present?
    assert response.headers["Retry-After"].to_i > 0

    json = response.parsed_body
    assert_equal "rate_limit_exceeded", json.dig("error", "code")
    assert_includes json.dig("error", "message"), "Too many requests"
  end

  test "Requirement 3: throttle counters expire after the configured period" do
    limit = 5 # signup/ip limit

    limit.times do
      post api_v1_signup_url, params: {
        user: { email_address: "new_#{SecureRandom.hex(4)}@example.com", password: "password" },
      }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json
    end

    # Next request is throttled
    post api_v1_signup_url, params: {
      user: { email_address: "new_blocked@example.com", password: "password" },
    }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json
    assert_response :too_many_requests

    # Advance time past the throttle period (60 seconds)
    travel 65.seconds do
      post api_v1_signup_url, params: {
        user: { email_address: "new_unblocked@example.com", password: "password" },
      }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json

      assert_not_equal 429, response.status, "Request after period expiry should not be throttled"
    end
  end

  test "the account limit counts a sign-in that names the account in the query string" do
    5.times do |i|
      post "#{api_v1_login_url}?identifier=victim@example.com", params: { password: "wrong" },
                                                                headers: { "REMOTE_ADDR" => "198.51.100.#{40 + i}" }, as: :json
      assert_not_equal 429, response.status
    end

    post api_v1_login_url, params: { identifier: "victim@example.com", password: "wrong" },
                           headers: { "REMOTE_ADDR" => "198.51.100.90" }, as: :json
    assert_response :too_many_requests, "the same account in the body is the same account"
  end

  test "the reset limit counts the address the controller reads, whatever else the body holds" do
    # PasswordsController#create reads `email` only; a decoy email_address must not change the key.
    3.times do |i|
      post api_v1_passwords_url, params: { email: "victim@example.com", email_address: "decoy#{i}@example.com" },
                                 headers: { "REMOTE_ADDR" => "198.51.100.#{50 + i}" }, as: :json
      assert_response :success
    end

    post "#{api_v1_passwords_url}?email=victim@example.com", params: {}, headers: { "REMOTE_ADDR" => "198.51.100.60" }, as: :json
    assert_response :too_many_requests
  end

  test "the order lookup limit counts an order number sent in the query string" do
    5.times do |i|
      post "#{lookup_api_v1_orders_url}?order_number=ORD-1", params: { contact: "a@example.com" },
                                                             headers: { "REMOTE_ADDR" => "198.51.100.#{70 + i}" }, as: :json
    end

    post lookup_api_v1_orders_url, params: { order_number: "ORD-1", contact: "a@example.com" },
                                   headers: { "REMOTE_ADDR" => "198.51.100.80" }, as: :json
    assert_response :too_many_requests
  end

  test "a trailing slash or a doubled slash does not escape the limit" do
    10.times do |i|
      post "/api/v1/login/", params: { email: "slash#{i}@example.com", password: "wrong" }, headers: { "REMOTE_ADDR" => "198.51.100.5" }, as: :json
    end

    post "/api/v1//login/", params: { email: "slash@example.com", password: "wrong" }, headers: { "REMOTE_ADDR" => "198.51.100.5" }, as: :json
    assert_response :too_many_requests
  end

  test "Requirement 4: different accounts do not share account-specific throttle counters" do
    limit = 5 # login/account limit
    target_account = "targeted_user@example.com"
    other_account = "innocent_user@example.com"

    # Exhaust throttle on target_account from varying IPs
    limit.times do |i|
      post api_v1_login_url, params: {
        identifier: target_account,
        password: "wrong_password",
      }, headers: { "REMOTE_ADDR" => "198.51.100.#{10 + i}" }, as: :json
    end

    # Next attempt for target_account is throttled
    post api_v1_login_url, params: {
      identifier: target_account,
      password: "wrong_password",
    }, headers: { "REMOTE_ADDR" => "198.51.100.99" }, as: :json
    assert_response :too_many_requests

    # Other account is NOT throttled and receives standard auth response
    post api_v1_login_url, params: {
      identifier: other_account,
      password: "wrong_password",
    }, headers: { "REMOTE_ADDR" => "198.51.100.99" }, as: :json

    assert_not_equal 429, response.status, "Different account must not share account-specific throttle"
  end

  test "the per-account login throttle counts a phone number however it is typed" do
    formats = ["9876543210", "098765 43210", "+91-98765-43210"]
    5.times do |i|
      post api_v1_login_url, params: { identifier: formats[i % 3], password: "wrong_password" },
                             headers: { "REMOTE_ADDR" => "198.51.100.#{120 + i}" }, as: :json
    end

    post api_v1_login_url, params: { identifier: "+91 98765 43210", password: "wrong_password" },
                           headers: { "REMOTE_ADDR" => "198.51.100.199" }, as: :json
    assert_response :too_many_requests
  end

  test "order previews that try a coupon code are throttled per IP" do
    20.times do |i|
      post preview_api_v1_orders_url, params: { coupon_code: "GUESS#{i}", items: [] },
                                      headers: { "REMOTE_ADDR" => "198.51.100.70" }, as: :json
      assert_not_equal 429, response.status
    end

    post preview_api_v1_orders_url, params: { coupon_code: "GUESS20", items: [] },
                                    headers: { "REMOTE_ADDR" => "198.51.100.70" }, as: :json
    assert_response :too_many_requests

    post preview_api_v1_orders_url, params: { items: [] }, headers: { "REMOTE_ADDR" => "198.51.100.70" }, as: :json
    assert_not_equal 429, response.status, "a preview without a coupon code isn't counted"
  end

  test "verification-email requests are throttled per IP" do
    5.times do |i|
      post "/api/v1/email_verification/resend", params: { email: "probe#{i}@example.com" },
                                                headers: { "REMOTE_ADDR" => "198.51.100.80" }, as: :json
      assert_not_equal 429, response.status
    end

    post "/api/v1/email_verification/resend", params: { email: "probe5@example.com" },
                                              headers: { "REMOTE_ADDR" => "198.51.100.80" }, as: :json
    assert_response :too_many_requests
  end

  test "the AI chat has a store-wide daily cap, whatever IPs the requests come from" do
    ENV["AI_CHAT_DAILY_LIMIT"] = "3"
    3.times do |i|
      post api_v1_chat_url, params: { message: "hats" }, headers: { "REMOTE_ADDR" => "198.51.100.#{150 + i}" }, as: :json
      assert_not_equal 429, response.status
    end

    post api_v1_chat_url, params: { message: "hats" }, headers: { "REMOTE_ADDR" => "198.51.100.160" }, as: :json
    assert_response :too_many_requests
  ensure
    ENV.delete("AI_CHAT_DAILY_LIMIT")
  end

  test "Requirement 5: IP-based throttling correctly tracks distinct client IPs" do
    limit = 5 # signup limit

    # Client A exhausts their limit
    limit.times do
      post api_v1_signup_url, params: {
        user: { email_address: "a_#{SecureRandom.hex(4)}@example.com", password: "password" },
      }, headers: { "REMOTE_ADDR" => "198.51.100.50" }, as: :json
    end

    post api_v1_signup_url, params: {
      user: { email_address: "a_blocked@example.com", password: "password" },
    }, headers: { "REMOTE_ADDR" => "198.51.100.50" }, as: :json
    assert_response :too_many_requests

    # Client B from a distinct IP is not affected
    post api_v1_signup_url, params: {
      user: { email_address: "b_allowed@example.com", password: "password" },
    }, headers: { "REMOTE_ADDR" => "198.51.100.51" }, as: :json

    assert_not_equal 429, response.status, "Independent client IP should not be throttled"
  end

  test "Requirement A: webhooks have generous threshold preserving legitimate gateway retries" do
    # Verify that webhooks allow high-frequency legitimate gateway deliveries
    25.times do |i|
      post api_v1_payments_webhook_url,
           params: "{}",
           headers: {
             "REMOTE_ADDR" => "198.51.100.80",
             "X-Razorpay-Signature" => "invalid_sig",
             "CONTENT_TYPE" => "application/json",
           }

      # Status is 401 (signature check), NOT 429 (rate-limited)
      assert_equal 401, response.status, "Webhook retry #{i + 1} must not be blocked by low auth throttle"
    end
  end

  test "Payment endpoints: create_order throttles abuse while preserving legitimate checkout" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      total: 100.00
    )
    headers = auth_headers_for(@user).merge("REMOTE_ADDR" => "198.51.100.90")

    # 15 requests allowed under payment/create_order throttle
    15.times do |i|
      post api_v1_payments_create_order_url, params: {
        order_id: order.id,
      }, headers: headers, as: :json

      if i == 0
        assert_response :created
      else
        assert_response :ok
      end
      assert_not_equal 429, response.status
    end

    # 16th request is throttled
    post api_v1_payments_create_order_url, params: {
      order_id: order.id,
    }, headers: headers, as: :json
    assert_response :too_many_requests

    # Verify order state remains intact and pending for retry
    assert_equal "pending", order.reload.status
    assert_equal "unpaid", order.payment_status
  end

  test "Requirement 9 & FIX 5: rate limiting tracks actual client IP behind proxy and rejects spoofed headers" do
    limit = 5
    proxy_ip = "172.18.0.2" # Docker internal proxy IP
    real_client_ip = "198.51.100.55"

    # All 5 requests come from the same real client IP behind proxy
    limit.times do |i|
      # Even if client tries to send a different spoofed IP in incoming forwarded header
      spoofed_header = "203.0.113.#{i + 1}, #{real_client_ip}"
      post api_v1_signup_url,
           params: {
             user: {
               name: "Proxy Customer #{i}",
               email_address: "proxy_customer_#{i}@example.com",
               password: "password123",
               password_confirmation: "password123",
             },
           },
           headers: {
             "REMOTE_ADDR" => proxy_ip,
             "HTTP_X_FORWARDED_FOR" => spoofed_header,
           },
           as: :json

      assert_not_equal 429, response.status, "Request #{i + 1} should be permitted"
    end

    # Request 6 from the same real client is throttled despite sending another fake spoof IP
    post api_v1_signup_url,
         params: {
           user: {
             name: "Proxy Blocked",
             email_address: "proxy_blocked@example.com",
             password: "password123",
             password_confirmation: "password123",
           },
         },
         headers: {
           "REMOTE_ADDR" => proxy_ip,
           "HTTP_X_FORWARDED_FOR" => "203.0.113.99, #{real_client_ip}",
         },
         as: :json

    assert_response :too_many_requests
    json = response.parsed_body
    assert_equal "rate_limit_exceeded", json.dig("error", "code")
  end

  test "the address form's suggestions and check are limited per IP" do
    headers = { "REMOTE_ADDR" => "198.51.100.120" }
    60.times do
      get "/api/v1/address_metadata/autocomplete", params: { q: "kora" }, headers: headers
      assert_response :success
    end
    get "/api/v1/address_metadata/autocomplete", params: { q: "kora" }, headers: headers
    assert_response :too_many_requests

    address = { "line1" => "12 MG Road", "city" => "Bengaluru", "state" => "Karnataka", "postal_code" => "560001", "country" => "IN" }
    20.times do
      post "/api/v1/address_metadata/validate", params: { address: address }, headers: headers, as: :json
      assert_response :success
    end
    post "/api/v1/address_metadata/validate", params: { address: address }, headers: headers, as: :json
    assert_response :too_many_requests
    assert_equal "rate_limit_exceeded", response.parsed_body.dig("error", "code")

    get "/api/v1/address_metadata/autocomplete", params: { q: "kora" }, headers: { "REMOTE_ADDR" => "198.51.100.121" }
    assert_response :success, "another IP has its own count"
  end

  test "a coupon tried inside the order is limited like one tried beside it" do
    headers = { "REMOTE_ADDR" => "198.51.100.40" }
    20.times do
      post preview_api_v1_orders_url, params: { order: { coupon_code: "GUESS" }, items: [] }, headers: headers, as: :json
      assert_not_equal 429, response.status
    end

    post preview_api_v1_orders_url, params: { order: { coupon_code: "GUESS" }, items: [] }, headers: headers, as: :json
    assert_response :too_many_requests
  end

  test "adding a format to the path doesn't get around a limit" do
    headers = { "REMOTE_ADDR" => "198.51.100.41" }
    30.times { post "/api/v1/refresh.json", headers: headers, as: :json }
    assert_not_equal 429, response.status

    post "/api/v1/refresh", headers: headers, as: :json
    assert_response :too_many_requests
  end
end
