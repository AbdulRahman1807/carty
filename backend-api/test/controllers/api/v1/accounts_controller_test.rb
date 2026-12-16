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

  test "GET /api/v1/account returns the signed-in user's own profile, without credentials" do
    get "/api/v1/account", as: :json
    assert_response :unauthorized

    get "/api/v1/account", headers: auth_headers_for(@user), as: :json
    assert_response :success
    assert_equal @user.email_address, response.parsed_body.dig("data", "email_address")
    assert_not_includes response.body, "password_digest"
  end

  test "PATCH /api/v1/account/password successfully changes password and issues fresh token" do
    old_token = session_token_for(@user, auth_time: 10.minutes.ago.to_i)

    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "newpassword123",
            password_confirmation: "newpassword123",
          },
          headers: { "Authorization" => "Bearer #{old_token}" },
          as: :json

    assert_response :success
    body = response.parsed_body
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
    refresh_body = response.parsed_body
    assert_includes refresh_body["error"], "Session revoked due to password change"
  end

  test "PATCH /api/v1/account/password rejects incorrect current password" do
    patch "/api/v1/account/password",
          params: {
            current_password: "wrong_password",
            password: "newpassword123",
            password_confirmation: "newpassword123",
          },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_equal false, body["success"]
    assert_includes body["error"], "Current password is incorrect"
  end

  test "PATCH /api/v1/account/password refuses a list in place of a password" do
    patch "/api/v1/account/password",
          params: { current_password: ["x"], password: ["newpassword123"] },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :unprocessable_entity
  end

  test "PATCH /api/v1/account/password rejects unchanged password" do
    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "password123",
            password_confirmation: "password123",
          },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "must be different from current password"
  end

  test "PATCH /api/v1/account/password validates password confirmation and minimum length" do
    # Mismatch
    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "newpassword123",
            password_confirmation: "different_password",
          },
          headers: auth_headers_for(@user),
          as: :json
    assert_response :unprocessable_entity

    # Too short (< 8 chars)
    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "short",
            password_confirmation: "short",
          },
          headers: auth_headers_for(@user),
          as: :json
    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "is too short"
  end

  test "password change responses never leak password_digest or internal credentials" do
    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "newpassword123",
            password_confirmation: "newpassword123",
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

  test "DELETE /api/v1/me requires password reauthentication" do
    delete "/api/v1/me",
           params: { password: "" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Password confirmation is required"
    assert_not @user.reload.deleted?

    # Wrong password
    delete "/api/v1/me",
           params: { password: "wrong_password" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :unprocessable_entity
    body = response.parsed_body
    assert_includes body["error"], "Password is incorrect"
    assert_not @user.reload.deleted?
  end

  test "DELETE /api/v1/me securely anonymizes user, cleans personal data, and preserves orders" do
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

    valid_token = session_token_for(@user)

    # Delete account
    delete "/api/v1/me",
           params: { password: "password123" },
           headers: { "Authorization" => "Bearer #{valid_token}" },
           as: :json

    assert_response :success
    body = response.parsed_body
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

    # Financial order and payment records are FULLY PRESERVED but customer PII is sanitized
    assert Order.exists?(order.id)
    assert Payment.exists?(payment.id)
    assert_equal order.id, payment.order_id
    assert_equal 100, order.total
    assert_equal "paid", order.payment_status

    # Direct PII is completely stripped from order snapshot
    reloaded_order = order.reload
    assert_not_includes reloaded_order.shipping_address, "123 Elm St"
    assert_not_includes reloaded_order.shipping_address, "Alice Smith"
    assert_not_includes reloaded_order.shipping_address, "9876543210"
    assert_includes reloaded_order.shipping_address, "[REDACTED]"
    assert_includes reloaded_order.shipping_address, "Deleted Customer"
    assert_includes reloaded_order.shipping_address, "Mumbai"
    assert_includes reloaded_order.shipping_address, "Maharashtra"
    assert_includes reloaded_order.shipping_address, "400050"
    assert_equal "Deleted Customer", reloaded_order.customer_name
    assert_not_equal "account_holder@example.com", reloaded_order.customer_email

    # Sessions are REVOKED immediately
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{valid_token}" }
    assert_response :unauthorized

    # Login attempts with original email fail
    post "/api/v1/login", params: { email: "account_holder@example.com", password: "password123" }, as: :json
    assert_response :unauthorized

    # Repeated deletion attempt with old token fails authentication
    delete "/api/v1/me",
           params: { password: "password123" },
           headers: { "Authorization" => "Bearer #{valid_token}" },
           as: :json
    assert_response :unauthorized
  end

  test "DELETE /api/v1/me does not touch other customers' order snapshots, payments, or addresses" do
    # Create another customer
    other_user = User.create!(
      email_address: "bob_other@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Bob Jones",
      phone_number: "9876543288",
      role: "customer",
      organization: @org
    )
    other_addr = Address.create!(
      user: other_user, full_name: "Bob Jones", phone_number: "9876543288",
      address_line_1: "789 Pine Rd", city: "Bengaluru", state: "Karnataka",
      postal_code: "560001"
    )
    other_order = Order.create!(
      user: other_user,
      organization: @org,
      order_number: "ORD-ACCT-OTHER-002",
      status: "confirmed",
      subtotal: 250,
      total: 250,
      payment_status: "paid",
      shipping_address: other_addr.to_order_snapshot.to_json
    )

    # Set up user's own order
    user_addr = Address.create!(
      user: @user, full_name: "Alice Smith", phone_number: "9876543210",
      address_line_1: "123 Elm St", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )
    user_order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-ACCT-USER-001",
      status: "confirmed",
      subtotal: 100,
      total: 100,
      payment_status: "paid",
      shipping_address: user_addr.to_order_snapshot.to_json
    )

    # Delete @user
    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success

    # Verify @user order snapshot is sanitized
    user_order.reload
    assert_not_includes user_order.shipping_address, "Alice Smith"
    assert_not_includes user_order.shipping_address, "123 Elm St"

    # Verify other_user records are 100% UNTOUCHED
    other_user.reload
    assert_not other_user.deleted?
    assert_equal "Bob Jones", other_user.name
    assert_equal "bob_other@example.com", other_user.email_address
    assert_equal 1, other_user.addresses.count

    other_order.reload
    assert_includes other_order.shipping_address, "Bob Jones"
    assert_includes other_order.shipping_address, "789 Pine Rd"
    assert_includes other_order.shipping_address, "560001"
    assert_equal "Bob Jones", other_order.customer_name
    assert_equal "bob_other@example.com", other_order.customer_email
  end

  test "DELETE /api/v1/me scrubs payment metadata and notification deliveries" do
    saved_addr = Address.create!(
      user: @user, full_name: "Alice Smith", phone_number: "9876543210",
      address_line_1: "123 Elm St", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-NOTIF-001",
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
      payment_reference: "PAY-NOTIF-001",
      gateway_response: {
        "id" => "pay_12345",
        "email" => "account_holder@example.com",
        "contact" => "+919876543299",
        "amount" => 10000,
        "currency" => "INR",
      }
    )
    delivery = NotificationDelivery.create!(
      notification_type: "order_confirmation",
      record_type: "Order",
      record_id: order.id,
      recipient: "account_holder@example.com",
      status: "delivered"
    )

    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success

    payment.reload
    assert_equal "[REDACTED]", payment.gateway_response["email"]
    assert_equal "[REDACTED]", payment.gateway_response["contact"]
    assert_equal 10000, payment.gateway_response["amount"]
    assert_equal "INR", payment.gateway_response["currency"]

    delivery.reload
    assert_equal "anonymized@deleted.local", delivery.recipient
  end

  test "an account is deleted through DELETE /api/v1/me only; there is no second route for it" do
    delete "/api/v1/account", params: { password: "password123" }, headers: auth_headers_for(@user), as: :json

    assert_response :not_found
    assert_not @user.reload.deleted?
  end

  test "DELETE /api/v1/me destroys user-authored reviews to ensure right to erasure" do
    product = Product.create!(
      name: "Review Test Product #{SecureRandom.hex(4)}",
      status: "active",
      organization: @org,
      category: categories(:clothing),
      variants_attributes: [{ name: "Standard", sku: "REV-TEST-#{SecureRandom.hex(4)}", price: 100, stock: 10 }]
    )
    review = Review.create!(
      organization: @org,
      product: product,
      user: @user,
      rating: 5,
      title: "Great product",
      body: "Loved using this product every single day."
    )
    assert Review.exists?(review.id)

    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert_not Review.exists?(review.id)
  end

  test "delayed payment completion on order of deleted account does not reintroduce customer PII" do
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-LATE-001",
      status: "confirmed",
      subtotal: 150,
      total: 150,
      payment_status: "unpaid"
    )
    payment = Payment.create!(
      order: order,
      amount: 150,
      status: "pending",
      payment_reference: "PAY-LATE-001"
    )

    # User deletes their account
    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert @user.reload.deleted?

    # Delayed gateway completion arrives with customer email, contact, and cardholder name
    payment.mark_completed!({
      "gateway_payment_id" => "pay_late_999",
      "email" => "account_holder@example.com",
      "contact" => "+919876543210",
      "vpa" => "alicesmith@oksbi",
      "card" => { "name" => "Alice Smith", "last4" => "4242", "network" => "Visa" },
      "amount" => 15000,
      "currency" => "INR",
    })

    payment.reload
    assert_equal "completed", payment.status
    assert_equal "pay_late_999", payment.gateway_payment_id
    # Assert all PII fields are redacted
    assert_equal "[REDACTED]", payment.gateway_response["email"]
    assert_equal "[REDACTED]", payment.gateway_response["contact"]
    assert_equal "[REDACTED]", payment.gateway_response["vpa"]
    assert_equal "[REDACTED]", payment.gateway_response.dig("card", "name")
    # Assert non-PII financial/card parameters remain intact
    assert_equal "4242", payment.gateway_response.dig("card", "last4")
    assert_equal "Visa", payment.gateway_response.dig("card", "network")
    assert_equal 15000, payment.gateway_response["amount"]
    assert_equal "INR", payment.gateway_response["currency"]
  end

  test "NotificationJob gracefully skips deleted user account" do
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-NOTIF-SKIP-01",
      status: "confirmed",
      subtotal: 100,
      total: 100,
      payment_status: "paid"
    )

    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert @user.reload.deleted?

    # Running NotificationJob for this order must not send mail and must not throw
    assert_no_emails do
      NotificationJob.perform_now("order_confirmation", "Order", order.id)
    end
  end

  test "DELETE /api/v1/me sanitizes customer OrderReturn records" do
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-RET-DEL-01",
      status: "delivered",
      subtotal: 100,
      total: 100,
      payment_status: "paid"
    )

    order_return = OrderReturn.create!(
      order: order,
      user: @user,
      organization: @org,
      status: "requested",
      reason: "Item too small, my phone is 9876543210",
      admin_notes: "Customer contacted via alice@example.com for return",
      refund_amount: 100,
      requested_at: Time.current
    )

    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert @user.reload.deleted?

    order_return.reload
    assert_equal "Return requested by customer", order_return.reason
    assert_equal "[REDACTED]", order_return.admin_notes
  end

  test "delayed refund operation webhook payload is scrubbed if customer was deleted" do
    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-REF-DEL-01",
      status: "delivered",
      subtotal: 100,
      total: 100,
      payment_status: "paid"
    )

    payment = Payment.create!(
      order: order,
      amount: 100,
      status: "completed",
      payment_reference: "PAY-REF-DEL-01"
    )

    refund_op = RefundOperation.create!(
      payment: payment,
      amount: 100,
      idempotency_key: "idem_ref_del_01",
      status: "submitted"
    )

    delete "/api/v1/me",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    assert @user.reload.deleted?

    # Late refund webhook processes
    refund_op.mark_processed!("rfnd_late_01", {
      "id" => "rfnd_late_01",
      "email" => "account_holder@example.com",
      "contact" => "+919876543210",
      "amount" => 10000,
      "currency" => "INR",
    })

    refund_op.reload
    assert_equal "processed", refund_op.status
    assert_equal "[REDACTED]", refund_op.gateway_response["email"]
    assert_equal "[REDACTED]", refund_op.gateway_response["contact"]
    assert_equal 10000, refund_op.gateway_response["amount"]
    assert_equal "INR", refund_op.gateway_response["currency"]
  end
end
