require "test_helper"

class Api::V1::EmailVerificationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  setup do
    @org = organizations(:default)
    @user = User.create!(
      email_address: "unverified_customer@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )
  end

  # =========================================================================
  # 1. VERIFY WITH TOKEN
  # =========================================================================

  test "POST /api/v1/email_verification/verify successfully verifies unverified account with valid token" do
    raw_token = @user.generate_email_verification_token!
    assert_not @user.reload.email_verified?

    post "/api/v1/email_verification/verify", params: { token: raw_token }, as: :json
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["email_verified"]

    @user.reload
    assert @user.email_verified?
    assert_not_nil @user.email_verified_at
    assert_nil @user.email_verification_token_digest
  end

  test "POST /api/v1/email_verification/verify rejects invalid token" do
    post "/api/v1/email_verification/verify", params: { token: "invalid_token_123" }, as: :json
    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_equal false, body["success"]
    assert_includes body["error"], "Invalid verification token"
  end

  test "POST /api/v1/email_verification/verify rejects expired token" do
    raw_token = @user.generate_email_verification_token!
    @user.update_columns(email_verification_sent_at: 25.hours.ago)

    post "/api/v1/email_verification/verify", params: { token: raw_token }, as: :json
    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_equal false, body["success"]
    assert_includes body["error"], "expired"
    assert_not @user.reload.email_verified?
  end

  test "POST /api/v1/email_verification/verify prevents token reuse" do
    raw_token = @user.generate_email_verification_token!

    # First attempt succeeds
    post "/api/v1/email_verification/verify", params: { token: raw_token }, as: :json
    assert_response :success

    # Second attempt with same token fails because digest was cleared
    post "/api/v1/email_verification/verify", params: { token: raw_token }, as: :json
    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_includes body["error"], "Invalid verification token"
  end

  test "POST /api/v1/email_verification/verify rejects blank token" do
    post "/api/v1/email_verification/verify", params: { token: "" }, as: :json
    assert_response :unprocessable_entity
  end

  # =========================================================================
  # 2. RESEND VERIFICATION & RATE LIMITING
  # =========================================================================

  test "POST /api/v1/email_verification/resend sends email and generates new token" do
    assert_emails 1 do
      post "/api/v1/email_verification/resend",
        params: { email: @user.email_address },
        as: :json
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["sent"]

    @user.reload
    assert_not_nil @user.email_verification_token_digest
    assert_not_nil @user.email_verification_sent_at
  end

  test "POST /api/v1/email_verification/resend enforces cooldown rate limiting" do
    @user.generate_email_verification_token! # Sets sent_at to Time.current

    post "/api/v1/email_verification/resend",
      params: { email: @user.email_address },
      as: :json

    assert_response :too_many_requests
    body = JSON.parse(response.body)
    assert_includes body["error"], "wait before requesting"
  end

  test "POST /api/v1/email_verification/resend handles already-verified accounts" do
    @user.update_columns(email_verified_at: Time.current)

    assert_no_emails do
      post "/api/v1/email_verification/resend",
        params: { email: @user.email_address },
        as: :json
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["verified"]
    assert_includes body["message"], "already verified"
  end

  test "POST /api/v1/email_verification/resend does not leak whether email exists (enumeration defense)" do
    assert_no_emails do
      post "/api/v1/email_verification/resend",
        params: { email: "nonexistent_user@example.com" },
        as: :json
    end

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["sent"]
    assert_includes body["message"], "If an account with that email exists"
  end

  # =========================================================================
  # 3. VERIFICATION STATUS
  # =========================================================================

  test "GET /api/v1/email_verification/status returns verification status for authenticated user" do
    get "/api/v1/email_verification/status", headers: auth_headers_for(@user)
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body["data"]["email_verified"]

    @user.update_columns(email_verified_at: Time.current)

    get "/api/v1/email_verification/status", headers: auth_headers_for(@user)
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["email_verified"]
  end
end
