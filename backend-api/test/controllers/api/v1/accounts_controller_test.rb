require "test_helper"

class Api::V1::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = User.create!(
      email_address: "account_holder@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Alice Smith",
      phone_number: "9876543299",
      role: "customer",
      organization: @org
    )
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  # =========================================================================
  # 1. AUTHENTICATED PASSWORD CHANGE
  # =========================================================================

  test "PATCH /api/v1/account/password successfully changes password and issues fresh token" do
    old_token = JsonWebToken.encode({ user_id: @user.id, auth_time: 10.minutes.ago.to_i })

    patch "/api/v1/account/password",
      params: {
        current_password: "password123",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      },
      headers: { "Authorization" => "Bearer #{old_token}" },
      as: :json

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["success"]
    assert body["data"]["token"].present?
    new_token = body["data"]["token"]

    # Verify user can authenticate with new password
    assert @user.reload.authenticate("newpassword123")
    assert_not @user.authenticate("password123")

    # Verify fresh token works
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{new_token}" }
    assert_response :success

    # Verify OLD token issued before password change is now REVOKED
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{old_token}" }
    assert_response :unauthorized

    # Verify refresh with old token is also REVOKED
    post "/api/v1/refresh", headers: { "Authorization" => "Bearer #{old_token}" }
    assert_response :unauthorized
    refresh_body = JSON.parse(response.body)
    assert_includes refresh_body["error"], "Session revoked due to password change"
  end

  test "PATCH /api/v1/account/password rejects incorrect current password" do
    patch "/api/v1/account/password",
      params: {
        current_password: "wrong_password",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_equal false, body["success"]
    assert_includes body["error"], "Current password is incorrect"
  end

  test "PATCH /api/v1/account/password rejects unchanged password" do
    patch "/api/v1/account/password",
      params: {
        current_password: "password123",
        password: "password123",
        password_confirmation: "password123"
      },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_includes body["error"], "must be different from current password"
  end

  test "PATCH /api/v1/account/password validates password confirmation and minimum length" do
    # Mismatch
    patch "/api/v1/account/password",
      params: {
        current_password: "password123",
        password: "newpassword123",
        password_confirmation: "different_password"
      },
      headers: auth_headers_for(@user),
      as: :json
    assert_response :unprocessable_entity

    # Too short (< 8 chars)
    patch "/api/v1/account/password",
      params: {
        current_password: "password123",
        password: "short",
        password_confirmation: "short"
      },
      headers: auth_headers_for(@user),
      as: :json
    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_includes body["error"], "is too short"
  end

  test "password change responses never leak password_digest or internal credentials" do
    patch "/api/v1/account/password",
      params: {
        current_password: "password123",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :success
    assert_not_includes response.body, "password_digest"
    assert_not_includes response.body, "password_salt"
    assert_not_includes response.body, "newpassword123"
  end

  # =========================================================================
  # 2. SECURE ACCOUNT DELETION & RETENTION POLICY
  # =========================================================================

  test "DELETE /api/v1/account requires password reauthentication" do
    delete "/api/v1/account",
      params: { password: "" },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_includes body["error"], "Password confirmation is required"
    assert_not @user.reload.deleted?

    # Wrong password
    delete "/api/v1/account",
      params: { password: "wrong_password" },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_includes body["error"], "Password is incorrect"
    assert_not @user.reload.deleted?
  end

  test "DELETE /api/v1/account securely anonymizes user, cleans personal data, and preserves orders" do
    # Set up user's active cart
    cart = Cart.create!(user: @user, organization: @org)
    cart.cart_items.create!(product: @product, product_variant: @variant, price: 100, quantity: 1)

    # Set up user's saved address
    saved_addr = Address.create!(
      user: @user, full_name: "Alice Smith", phone_number: "9876543210",
      address_line_1: "123 Elm St", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    # Place an order (financial record)
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-ACCT-TEST-001",
      status: "confirmed",
      subtotal: 100,
      total: 100,
      payment_status: "paid",
      shipping_address: saved_addr.to_order_snapshot.to_json
    )
    payment = Payment.create!(
      order: order,
      amount: 100,
      status: "completed",
      payment_reference: "PAY-ACCT-001"
    )

    valid_token = JsonWebToken.encode({ user_id: @user.id, auth_time: Time.current.to_i })

    # Delete account
    delete "/api/v1/account",
      params: { password: "password123" },
      headers: { "Authorization" => "Bearer #{valid_token}" },
      as: :json

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body["data"]["deleted"]

    @user.reload
    assert @user.deleted?
    assert_not_nil @user.deleted_at
    assert_equal "Deleted User", @user.name
    assert_nil @user.phone_number
    assert_not_equal "account_holder@example.com", @user.email_address
    assert_includes @user.email_address, "anonymized.local"

    # User's active cart and saved addresses are destroyed
    assert_nil Cart.find_by(id: cart.id)
    assert_equal 0, @user.addresses.count

    # Financial order and payment records are FULLY PRESERVED
    assert Order.exists?(order.id)
    assert Payment.exists?(payment.id)
    assert_equal order.id, payment.order_id
    assert_includes order.reload.shipping_address, "123 Elm St"

    # Sessions are REVOKED immediately
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{valid_token}" }
    assert_response :unauthorized

    # Login attempts with original email fail
    post "/api/v1/login", params: { email: "account_holder@example.com", password: "password123" }, as: :json
    assert_response :unauthorized

    # Repeated deletion attempt fails
    delete "/api/v1/account",
      params: { password: "password123" },
      headers: { "Authorization" => "Bearer #{valid_token}" },
      as: :json
    assert_response :unauthorized
  end

  test "DELETE /api/v1/me alias route performs secure account deletion" do
    delete "/api/v1/me",
      params: { password: "password123" },
      headers: auth_headers_for(@user),
      as: :json

    assert_response :success
    assert @user.reload.deleted?
  end
end
