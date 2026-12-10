require "test_helper"

class Api::V1::Phase5AcceptanceAuditTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  setup do
    @org = organizations(:default)
    @user = User.create!(
      email_address: "audit_customer@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Audit User",
      phone_number: "9876543201",
      role: "customer",
      organization: @org
    )
    @other_user = User.create!(
      email_address: "audit_other@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Other User",
      phone_number: "9876543202",
      role: "customer",
      organization: @org
    )
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  # =========================================================================
  # CHECK 1: ACCOUNT DELETION, TRANSACTION ROLLBACK & DATA RETENTION
  # =========================================================================

  test "Check 1: Account deletion rolls back entirely if transaction fails" do
    # Simulate database failure during save!
    @user.define_singleton_method(:save!) do |*_args|
      raise ActiveRecord::StatementInvalid, "Simulated database connection failure"
    end

    assert_raises(ActiveRecord::StatementInvalid) do
      @user.anonymize_and_delete!("password123")
    end

    # Reload user - MUST NOT be deleted or modified
    @user.reload
    assert_not @user.deleted?
    assert_equal "audit_customer@example.com", @user.email_address
    assert_equal "Audit User", @user.name
    assert_equal "9876543201", @user.phone_number
    assert @user.authenticate("password123")
  end

  test "Check 1: Account deletion preserves historical orders and retains shipping snapshot" do
    saved_addr = Address.create!(
      user: @user,
      full_name: "Audit User",
      phone_number: "9876543201",
      address_line_1: "742 Evergreen Terrace",
      city: "Mumbai",
      state: "Maharashtra",
      postal_code: "400050"
    )

    order = Order.create!(
      user: @user,
      organization: @org,
      order_number: "ORD-AUDIT-001",
      status: "confirmed",
      subtotal: 150,
      total: 150,
      payment_status: "paid",
      shipping_address: saved_addr.to_order_snapshot.to_json
    )

    delete "/api/v1/account",
           params: { password: "password123" },
           headers: auth_headers_for(@user),
           as: :json

    assert_response :success
    @user.reload
    assert @user.deleted?

    # Verify order record is intact
    assert Order.exists?(order.id)
    reloaded_order = Order.find(order.id)
    assert_equal @user.id, reloaded_order.user_id

    # Verify order shipping snapshot anonymizes personal PII while preserving regional tax fields (DATA-01)
    assert_not_includes reloaded_order.shipping_address, "742 Evergreen Terrace"
    assert_not_includes reloaded_order.shipping_address, "Audit User"
    assert_includes reloaded_order.shipping_address, "Deleted Customer"
    assert_includes reloaded_order.shipping_address, "[REDACTED]"
    assert_includes reloaded_order.shipping_address, "Mumbai"
    assert_includes reloaded_order.shipping_address, "Maharashtra"
  end

  # =========================================================================
  # CHECK 2: JWT SESSION INVALIDATION (BEFORE, DURING, AND AFTER PASSWORD CHANGE)
  # =========================================================================

  test "Check 2: JWT session lifecycle correctly handles tokens issued before, during, and after password change" do
    base_time = 10.minutes.ago.to_i

    # Token issued BEFORE password change
    token_before = session_token_for(@user, auth_time: base_time)

    # Perform password change
    patch "/api/v1/account/password",
          params: {
            current_password: "password123",
            password: "newpassword123",
            password_confirmation: "newpassword123",
          },
          headers: { "Authorization" => "Bearer #{token_before}" },
          as: :json

    assert_response :success
    token_during = response.parsed_body["data"]["token"]
    assert token_during.present?

    # Token issued AFTER password change (e.g. fresh login)
    post "/api/v1/login",
         params: { email_address: @user.email_address, password: "newpassword123" },
         as: :json
    token_after = response.parsed_body.dig("data", "token")
    assert token_after.present?

    # 1. Token BEFORE must be rejected
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_before}" }
    assert_response :unauthorized

    # 2. Token DURING (the new token issued by change_password endpoint) must be accepted
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_during}" }
    assert_response :success

    # 3. Token AFTER (issued by subsequent login) must be accepted
    get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_after}" }
    assert_response :success

    # 4. Token refresh with token_before must be rejected
    post "/api/v1/refresh", headers: { "Authorization" => "Bearer #{token_before}" }
    assert_response :unauthorized
  end

  test "Check 2: Absolute session lifetime (90 days) is strictly enforced on tokens" do
    expired_auth_time = 91.days.ago.to_i
    expired_token = JWT.encode(
      { user_id: @user.id, exp: 1.hour.from_now.to_i, auth_time: expired_auth_time },
      JsonWebToken.secret_key,
      "HS256"
    )

    get "/api/v1/me", headers: { "Authorization" => "Bearer #{expired_token}" }
    assert_response :unauthorized
  end

  # =========================================================================
  # CHECK 3: EMAIL VERIFICATION CONCURRENCY & SECURITY
  # =========================================================================

  test "Check 3: Concurrent verification attempts on the same single-use token" do
    raw_token = @user.generate_email_verification_token!

    # Execute two parallel threads verifying the exact same token
    results = []
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          res = User.verify_email_with_token(raw_token)
          results << res[:success]
        end
      end
    end
    threads.each(&:join)

    # Exactly one attempt must succeed, the other must fail
    assert_equal 1, results.count(true)
    assert_equal 1, results.count(false)
    assert @user.reload.email_verified?
  end

  test "Check 3: Concurrent resend verification attempts strictly respect cooldown rate limiting" do
    # Two threads attempt to resend simultaneously
    responses = []
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          # Signed in: a request without signing in always gets the same 200, so it can't show the cooldown.
          post "/api/v1/email_verification/resend",
               headers: auth_headers_for(@user),
               as: :json
          responses << response.status
        end
      end
    end
    threads.each(&:join)

    # One must succeed (200), and the other must be rate-limited (429)
    assert_includes responses, 200
    assert_includes responses, 429
  end

  # =========================================================================
  # CHECK 4: CONCURRENT DEFAULT ADDRESS UPDATES
  # =========================================================================

  test "Check 4: Concurrent default address updates preserve single default invariant" do
    addr_1 = Address.create!(
      user: @user, full_name: "Addr 1", phone_number: "9876543201",
      address_line_1: "Street 1", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050", is_default: true
    )
    addr_2 = Address.create!(
      user: @user, full_name: "Addr 2", phone_number: "9876543201",
      address_line_1: "Street 2", city: "Mumbai", state: "Maharashtra",
      postal_code: "400051", is_default: false
    )

    # Two concurrent threads updating default
    threads = []
    threads << Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        addr_1.make_default!
      end
    end
    threads << Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        addr_2.make_default!
      end
    end
    threads.each(&:join)

    # Invariant: exactly one default address exists for the user and address_type
    defaults_count = @user.addresses.where(address_type: "shipping", is_default: true).count
    assert_equal 1, defaults_count
  end
end
