require "test_helper"

class RackAttackTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  setup do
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
  end

  test "Requirement 1 & C: requests below limit succeed and exceeding limit returns structured 429" do
    limit = 10 # login/ip limit

    # Requests 1..10 do not trigger rate limiting
    limit.times do |i|
      post api_v1_login_url, params: {
        email: "test_ip_#{i}@example.com",
        password: "wrong_password"
      }, headers: { "REMOTE_ADDR" => "198.51.100.1" }, as: :json

      assert_not_equal 429, response.status, "Request #{i + 1} should not be rate limited"
    end

    # Request 11 exceeds the IP limit
    post api_v1_login_url, params: {
      email: "test_ip_exceeded@example.com",
      password: "wrong_password"
    }, headers: { "REMOTE_ADDR" => "198.51.100.1" }, as: :json

    assert_response :too_many_requests
    assert_equal "application/json; charset=utf-8", response.headers["Content-Type"]
    assert response.headers["Retry-After"].present?
    assert response.headers["Retry-After"].to_i > 0

    json = JSON.parse(response.body)
    assert_equal "rate_limit_exceeded", json.dig("error", "code")
    assert_includes json.dig("error", "message"), "Too many requests"
  end

  test "Requirement 3: throttle counters expire after the configured period" do
    limit = 5 # signup/ip limit

    limit.times do
      post api_v1_signup_url, params: {
        user: { email_address: "new_#{SecureRandom.hex(4)}@example.com", password: "password" }
      }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json
    end

    # Next request is throttled
    post api_v1_signup_url, params: {
      user: { email_address: "new_blocked@example.com", password: "password" }
    }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json
    assert_response :too_many_requests

    # Advance time past the throttle period (60 seconds)
    travel 65.seconds do
      post api_v1_signup_url, params: {
        user: { email_address: "new_unblocked@example.com", password: "password" }
      }, headers: { "REMOTE_ADDR" => "198.51.100.2" }, as: :json

      assert_not_equal 429, response.status, "Request after period expiry should not be throttled"
    end
  end

  test "Requirement 4: different accounts do not share account-specific throttle counters" do
    limit = 5 # login/account limit
    target_account = "targeted_user@example.com"
    other_account = "innocent_user@example.com"

    # Exhaust throttle on target_account from varying IPs
    limit.times do |i|
      post api_v1_login_url, params: {
        email: target_account,
        password: "wrong_password"
      }, headers: { "REMOTE_ADDR" => "198.51.100.#{10 + i}" }, as: :json
    end

    # Next attempt for target_account is throttled
    post api_v1_login_url, params: {
      email: target_account,
      password: "wrong_password"
    }, headers: { "REMOTE_ADDR" => "198.51.100.99" }, as: :json
    assert_response :too_many_requests

    # Other account is NOT throttled and receives standard auth response
    post api_v1_login_url, params: {
      email: other_account,
      password: "wrong_password"
    }, headers: { "REMOTE_ADDR" => "198.51.100.99" }, as: :json

    assert_not_equal 429, response.status, "Different account must not share account-specific throttle"
  end

  test "Requirement 5: IP-based throttling correctly tracks distinct client IPs" do
    limit = 5 # signup limit

    # Client A exhausts their limit
    limit.times do
      post api_v1_signup_url, params: {
        user: { email_address: "a_#{SecureRandom.hex(4)}@example.com", password: "password" }
      }, headers: { "REMOTE_ADDR" => "198.51.100.50" }, as: :json
    end

    post api_v1_signup_url, params: {
      user: { email_address: "a_blocked@example.com", password: "password" }
    }, headers: { "REMOTE_ADDR" => "198.51.100.50" }, as: :json
    assert_response :too_many_requests

    # Client B from a distinct IP is not affected
    post api_v1_signup_url, params: {
      user: { email_address: "b_allowed@example.com", password: "password" }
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
             "CONTENT_TYPE" => "application/json"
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
      shipping_address: "{}"
    )
    headers = auth_headers_for(@user).merge("REMOTE_ADDR" => "198.51.100.90")

    # 15 requests allowed under payment/create_order throttle
    15.times do
      post api_v1_payments_create_order_url, params: {
        order_id: order.id
      }, headers: headers, as: :json
      assert_not_equal 429, response.status
    end

    # 16th request is throttled
    post api_v1_payments_create_order_url, params: {
      order_id: order.id
    }, headers: headers, as: :json
    assert_response :too_many_requests

    # Verify order state remains intact and pending for retry
    assert_equal "pending", order.reload.status
    assert_equal "unpaid", order.payment_status
  end
end
