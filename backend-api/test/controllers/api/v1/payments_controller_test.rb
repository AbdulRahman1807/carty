require "test_helper"

module Api
  module V1
    class PaymentsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = users(:customer)
        @admin = users(:admin)
        @org = organizations(:default)
        @product = products(:tshirt)
        @variant = product_variants(:tshirt_medium)
        @headers = auth_headers_for(@user)

        # Create an order with items and computed totals
        @order = Order.create!(
          user: @user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        @order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 50.0,
          quantity: 2
        )
        @order.reload
      end

      def create_pending_payment(order = @order, rzp_order_id = "order_test_123")
        order.payments.create!(
          provider: "razorpay",
          payment_reference: rzp_order_id,
          amount: order.total,
          currency: "INR",
          status: "pending"
        )
      end

      # A captured payment and its order marked paid, as checkout leaves them
      # (PaymentConfirmation), for tests that start from a paid order.
      def capture_payment!(payment, gateway_payment_id)
        payment.mark_completed!({ "id" => gateway_payment_id })
        payment.order.update_columns(status: "confirmed", payment_status: "paid")
        payment
      end

      def checkout_signature(order_id, payment_id)
        OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::KEY_SECRET, "#{order_id}|#{payment_id}")
      end

      def webhook_signature(raw_body)
        OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw_body)
      end

      def webhook_payload(event:, order_id:, payment_id: "pay_test_999", amount: nil, currency: "INR", event_id: nil)
        amount ||= (@order.total * 100).to_i
        {
          "event" => event,
          "event_id" => event_id || "evt_#{SecureRandom.hex(8)}",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment_id,
                "order_id" => order_id,
                "amount" => amount,
                "currency" => currency,
                "status" => event == "payment.failed" ? "failed" : "captured",
                "error_description" => event == "payment.failed" ? "Payment failed at bank" : nil
              }
            }
          }
        }
      end

      # =============================================================
      # Step 2.1: Razorpay Configuration & Credentials
      # =============================================================
      test "Step 2.1: gateway is configured from the environment in test mode" do
        gateway = RazorpayGateway.for_store(@org)
        assert gateway.configured?
        assert gateway.test_mode?
      end

      test "Step 2.1: no gateway when Razorpay keys are not set" do
        ENV.delete("RAZORPAY_KEY_ID")
        ENV.delete("RAZORPAY_KEY_SECRET")
        assert_nil RazorpayGateway.for_store(@org)
      end

      test "Step 2.1: filter_parameters masks payment secrets and signatures in logs" do
        filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
        filtered = filter.filter({
          "signature" => "sec_sig_123",
          "razorpay_signature" => "sec_rzp_456",
          "key_secret" => "secret_key_789",
          "webhook_secret" => "secret_wh_012",
          "order_id" => 123
        })
        assert_equal "[FILTERED]", filtered["signature"]
        assert_equal "[FILTERED]", filtered["razorpay_signature"]
        assert_equal "[FILTERED]", filtered["key_secret"]
        assert_equal "[FILTERED]", filtered["webhook_secret"]
        assert_equal 123, filtered["order_id"]
      end

      test "Step 2.1: gateway signature verification validates HMAC accurately" do
        order_id = "order_12345"
        payment_id = "pay_67890"
        valid_sig = checkout_signature(order_id, payment_id)

        assert RazorpayGateway.for_store(@org).verify_payment_signature(
          razorpay_order_id: order_id,
          razorpay_payment_id: payment_id,
          razorpay_signature: valid_sig
        )

        assert_not RazorpayGateway.for_store(@org).verify_payment_signature(
          razorpay_order_id: order_id,
          razorpay_payment_id: payment_id,
          razorpay_signature: "tampered_signature"
        )
      end

      # =============================================================
      # Step 2.2: POST /api/v1/payments/create_order
      # =============================================================
      test "Step 2.2: creates a Razorpay gateway order with amount calculated from persisted order" do
        expected_paise = (@order.total * 100).to_i
        assert expected_paise > 0

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :created
        json = JSON.parse(response.body)
        data = json["data"]

        assert_not_nil data["razorpay_order_id"]
        assert_equal expected_paise, data["amount"]
        assert_equal "INR", data["currency"]
        assert_equal false, data["is_reused"]

        payment = @order.payments.find_by(payment_reference: data["razorpay_order_id"])
        assert_not_nil payment
        assert_equal "pending", payment.status
        assert_equal @order.total, payment.amount
      end

      test "Step 2.2: strictly ignores client-sent amount to prevent price tampering" do
        expected_paise = (@order.total * 100).to_i

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id,
          amount: 100
        }, headers: @headers, as: :json

        assert_response :created
        json = JSON.parse(response.body)
        data = json["data"]

        assert_equal expected_paise, data["amount"]
        payment = @order.payments.find_by(payment_reference: data["razorpay_order_id"])
        assert_equal @order.total, payment.amount
      end

      test "Step 2.2: retries are idempotent and reuse existing pending Razorpay order" do
        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :created
        first_data = JSON.parse(response.body)["data"]
        first_rzp_order_id = first_data["razorpay_order_id"]
        assert_equal false, first_data["is_reused"]
        assert_equal 1, @order.payments.count

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :ok
        second_data = JSON.parse(response.body)["data"]

        assert_equal first_rzp_order_id, second_data["razorpay_order_id"]
        assert_equal true, second_data["is_reused"]
        assert_equal 1, @order.payments.count
      end

      test "Step 2.2: database partial unique index prevents duplicate active pending payments" do
        create_pending_payment(@order, "order_existing_123")

        assert_raises(ActiveRecord::RecordNotUnique) do
          create_pending_payment(@order, "order_duplicate_456")
        end
      end

      test "Step 2.2: rejects payment creation if order is already paid" do
        @order.update!(payment_status: "paid")

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "already been paid"
      end

      test "Step 2.2: rejects payment creation if order is cancelled" do
        @order.update!(status: "cancelled")

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "cancelled"
      end

      test "Step 2.2: expired order releases inventory and rejects payment creation" do
        initial_stock = @variant.stock
        @order.update!(expires_at: 10.minutes.ago)

        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "expired"

        assert_equal "cancelled", @order.reload.status
        assert @order.inventory_released?
        assert_equal initial_stock + 2, @variant.reload.stock
      end

      test "Step 2.2: customer cannot initiate payment for another customer's order" do
        other_customer = users(:admin)
        other_order = Order.create!(
          user: other_customer,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 50.0,
          quantity: 1
        )
        other_order.reload

        post api_v1_payments_create_order_url, params: {
          order_id: other_order.id
        }, headers: @headers, as: :json

        assert_response :forbidden
      end

      test "Step 2.2: guest checkout order without guest token is rejected with 401" do
        guest_user = User.create!(
          email_address: "guest-orders+carty-store@example.local",
          password: "password123",
          password_confirmation: "password123",
          role: :customer,
          organization: @org,
          name: "Guest Customer"
        )
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )
        guest_order.reload

        # Attempt to create payment without guest token
        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, as: :json

        assert_response :unauthorized
        json = JSON.parse(response.body)
        assert_equal "Valid guest order authorization token is required", json["error"]
      end

      test "Step 2.2: guest checkout order with invalid or tampered token is rejected with 401" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )
        guest_order.reload

        # Attempt with spoofed / wrong token
        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, headers: { "X-Guest-Order-Token" => "tampered_token_xyz" }, as: :json

        assert_response :unauthorized
      end

      test "Step 2.2: changing order_id to another guest order fails authorization" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order_a = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order_a.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        token_a = guest_order_a.raw_guest_token

        guest_order_b = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order_b.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 50.0, quantity: 1)

        # Attacker tries to use Token A against Order B's order_id
        post api_v1_payments_create_order_url, params: {
          order_id: guest_order_b.id
        }, headers: { "X-Guest-Order-Token" => token_a }, as: :json

        assert_response :unauthorized
      end

      test "Step 2.2: legitimate guest checkout order with valid guest token allows payment creation" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )
        guest_order.reload
        valid_token = guest_order.raw_guest_token

        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, headers: { "X-Guest-Order-Token" => valid_token }, as: :json

        assert_response :created
        json = JSON.parse(response.body)
        assert_not_nil json["data"]["razorpay_order_id"]
        assert_equal (guest_order.total * 100).to_i, json["data"]["amount"]
      end

      test "Step 2.2: legitimate guest can provide guest_token in request body" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )
        guest_order.reload
        valid_token = guest_order.raw_guest_token

        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id,
          guest_token: valid_token
        }, as: :json

        assert_response :created
        json = JSON.parse(response.body)
        assert_not_nil json["data"]["razorpay_order_id"]
      end

      test "Step 2.2: authenticated customer cannot access guest order of another customer" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )

        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, headers: @headers, as: :json

        assert_response :forbidden
      end

      test "Step 2.2: store admin can create payment order for guest order" do
        admin_headers = auth_headers_for(@admin)
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 30.0,
          quantity: 1
        )

        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, headers: admin_headers, as: :json

        assert_response :created
      end

      test "Step 2.2: legacy guest order with nil guest_token_digest fails closed and rejects payment creation" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        legacy_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        legacy_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        legacy_order.update_columns(guest_token_digest: nil)

        post api_v1_payments_create_order_url, params: { order_id: legacy_order.id }, as: :json
        assert_response :unauthorized

        post api_v1_payments_create_order_url, params: { order_id: legacy_order.id }, headers: { "X-Guest-Order-Token" => "some_token" }, as: :json
        assert_response :unauthorized
      end

      test "Step 2.2: bearer prefix in X-Guest-Order-Token header is accepted for payment creation" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        valid_token = guest_order.raw_guest_token

        post api_v1_payments_create_order_url, params: {
          order_id: guest_order.id
        }, headers: { "X-Guest-Order-Token" => "Bearer #{valid_token}" }, as: :json

        assert_response :created
      end

      test "Step 2.2: unauthenticated request for registered customer order is rejected" do
        post api_v1_payments_create_order_url, params: {
          order_id: @order.id
        }, as: :json

        assert_response :unauthorized
      end

      # =============================================================
      # Step 2.3: POST /api/v1/payments/verify (Checkout Verification)
      # =============================================================
      test "Step 2.3: valid checkout signature confirms order and completes payment" do
        rzp_order_id = "order_test_v1"
        rzp_payment_id = "pay_test_p1"
        payment = create_pending_payment(@order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        post api_v1_payments_verify_url, params: {
          order_id: @order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: @headers, as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal true, json["success"]
        assert_equal "confirmed", json["data"]["status"]
        assert_equal "paid", json["data"]["payment_status"]
        assert_equal false, json["data"]["requires_review"]

        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", payment.reload.status
      end

      test "Step 2.3: invalid checkout signature is rejected and leaves the payment untouched" do
        rzp_order_id = "order_test_v2"
        rzp_payment_id = "pay_test_p2"
        payment = create_pending_payment(@order, rzp_order_id)

        post api_v1_payments_verify_url, params: {
          order_id: @order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: "forged_signature_hex"
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        assert_equal "pending", @order.reload.status
        assert_equal "unpaid", @order.payment_status
        # Client input must not change payment state: a forged signature is rejected, but the
        # genuine pending payment stays payable (the webhook remains authoritative).
        assert_equal "pending", payment.reload.status
      end

      test "Step 2.3: rejects verification if payment belongs to another order" do
        other_order = Order.create!(
          user: @user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 50.0,
          quantity: 1
        )
        other_order.reload

        rzp_order_id = "order_test_v3"
        rzp_payment_id = "pay_test_p3"
        create_pending_payment(@order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        # Pass other_order's ID with payment belonging to @order
        post api_v1_payments_verify_url, params: {
          order_id: other_order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "not belong"
      end

      test "Step 2.3: rejects verification on payment amount or currency mismatch" do
        rzp_order_id = "order_test_v4"
        rzp_payment_id = "pay_test_p4"
        create_pending_payment(@order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        # Amount mismatch
        post api_v1_payments_verify_url, params: {
          order_id: @order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig,
          amount: 999999
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "amount mismatch"

        # Currency mismatch
        post api_v1_payments_verify_url, params: {
          order_id: @order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig,
          currency: "USD"
        }, headers: @headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "currency mismatch"
      end

      test "Step 2.3: guest checkout verification without guest token is rejected with 401" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        guest_order.reload

        rzp_order_id = "order_guest_v1"
        rzp_payment_id = "pay_guest_p1"
        create_pending_payment(guest_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        # Unauthenticated request without token
        post api_v1_payments_verify_url, params: {
          order_id: guest_order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, as: :json

        assert_response :unauthorized
        json = JSON.parse(response.body)
        assert_equal "Valid guest order authorization token is required", json["error"]
      end

      test "Step 2.3: guest checkout verification with invalid token is rejected with 401" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        guest_order.reload

        rzp_order_id = "order_guest_v2"
        rzp_payment_id = "pay_guest_p2"
        create_pending_payment(guest_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        post api_v1_payments_verify_url, params: {
          order_id: guest_order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: { "X-Guest-Order-Token" => "invalid_guest_token" }, as: :json

        assert_response :unauthorized
      end

      test "Step 2.3: guest checkout verification with valid guest token succeeds and confirms order" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        guest_order.reload
        valid_token = guest_order.raw_guest_token

        rzp_order_id = "order_guest_v3"
        rzp_payment_id = "pay_guest_p3"
        payment = create_pending_payment(guest_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        post api_v1_payments_verify_url, params: {
          order_id: guest_order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: { "X-Guest-Order-Token" => valid_token }, as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal true, json["success"]
        assert_equal "confirmed", json["data"]["status"]
        assert_equal "paid", json["data"]["payment_status"]
        assert_equal "confirmed", guest_order.reload.status
        assert_equal "paid", guest_order.payment_status
        assert_equal "completed", payment.reload.status
      end

      test "Step 2.3: authenticated customer cannot verify guest order of another customer" do
        guest_user = User.find_or_create_by!(email_address: "guest-orders+carty-store@example.local", org_id: @org.id) do |u|
          u.password = "password123"
          u.password_confirmation = "password123"
          u.role = :customer
          u.organization = @org
          u.name = "Guest Customer"
        end
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 30.0, quantity: 1)
        guest_order.reload

        rzp_order_id = "order_guest_v4"
        rzp_payment_id = "pay_guest_p4"
        create_pending_payment(guest_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        post api_v1_payments_verify_url, params: {
          order_id: guest_order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: @headers, as: :json

        assert_response :forbidden
      end

      test "Step 2.3: late checkout verification after inventory release flags payment_requires_review" do
        rzp_order_id = "order_test_v5"
        rzp_payment_id = "pay_test_p5"
        payment = create_pending_payment(@order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        # Order expired and stock was released
        @order.expire!
        assert @order.inventory_released?
        assert_equal "cancelled", @order.status

        post api_v1_payments_verify_url, params: {
          order_id: @order.id,
          razorpay_order_id: rzp_order_id,
          razorpay_payment_id: rzp_payment_id,
          razorpay_signature: valid_sig
        }, headers: @headers, as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "payment_requires_review", json["data"]["status"]
        assert_equal true, json["data"]["requires_review"]

        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", payment.reload.status
      end

      # =============================================================
      # Step 2.4: POST /api/v1/payments/webhook (Authoritative Signal)
      # =============================================================
      test "Step 2.4: valid webhook signature over raw request body confirms order and completes payment" do
        rzp_order_id = "order_test_wh1"
        payment = create_pending_payment(@order, rzp_order_id)
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "success", json["status"]

        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", payment.reload.status
      end

      test "Step 2.4: invalid webhook signature is rejected with unauthorized" do
        rzp_order_id = "order_test_wh2"
        create_pending_payment(@order, rzp_order_id)
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id)
        raw_body = payload.to_json

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => "invalid_signature", "CONTENT_TYPE" => "application/json" }

        assert_response :unauthorized
        assert_equal "pending", @order.reload.status
      end

      test "Step 2.4: durable webhook deduplication rejects duplicate delivery without duplicate side effects" do
        rzp_order_id = "order_test_wh3"
        payment = create_pending_payment(@order, rzp_order_id)
        fixed_event_id = "evt_dedup_test_001"
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id, event_id: fixed_event_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        # Delivery 1: Processes normally
        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        assert_equal "success", JSON.parse(response.body)["status"]
        assert_equal 1, PaymentEvent.where(event_id: fixed_event_id).count

        # Delivery 2: Exact duplicate event_id
        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json2 = JSON.parse(response.body)
        assert_equal "already_processed", json2["status"]
        assert_equal fixed_event_id, json2["event_id"]
        # Database constraint prevented second event record
        assert_equal 1, PaymentEvent.where(event_id: fixed_event_id).count
      end

      test "Step 2.4: duplicate captured event with different event_id does not cause duplicate side effects" do
        rzp_order_id = "order_test_wh4"
        payment = create_pending_payment(@order, rzp_order_id)

        # Mark payment already completed
        payment.update!(status: "completed")
        @order.update!(status: "confirmed", payment_status: "paid")

        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "already_completed", json["status"]
        assert_equal "confirmed", @order.reload.status
      end

      test "Step 2.4: out-of-order failure event does not downgrade an already completed payment" do
        rzp_order_id = "order_test_wh5"
        payment = create_pending_payment(@order, rzp_order_id)

        # Payment already captured
        payment.mark_completed!({ "id" => "pay_test_completed" })
        @order.update!(status: "confirmed", payment_status: "paid")

        # Delayed failure event arrives
        payload = webhook_payload(event: "payment.failed", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "preserved_completed_state", json["status"]

        # Status must remain strictly completed and confirmed!
        assert_equal "completed", payment.reload.status
        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
      end

      test "Step 2.4: payment failure while pending records failure without releasing inventory prematurely" do
        rzp_order_id = "order_test_wh6"
        payment = create_pending_payment(@order, rzp_order_id)
        initial_stock = @variant.stock

        payload = webhook_payload(event: "payment.failed", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        assert_equal "failed", payment.reload.status
        # Order remains pending so customer can retry before expiration
        assert_equal "pending", @order.reload.status
        assert_not @order.inventory_released?
        assert_equal initial_stock, @variant.reload.stock
      end

      test "Step 2.4: late successful payment after inventory release flags payment_requires_review" do
        rzp_order_id = "order_test_wh7"
        payment = create_pending_payment(@order, rzp_order_id)

        # Order expired and inventory was released
        @order.expire!
        assert @order.inventory_released?
        assert_equal "cancelled", @order.status

        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", payment.reload.status
      end

      test "Step 2.4: webhook amount mismatch flags payment_requires_review and refuses confirmation" do
        rzp_order_id = "order_test_wh8"
        payment = create_pending_payment(@order, rzp_order_id)

        # Send event with fraudulent amount
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id, amount: 999999)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "amount_mismatch", json["status"]

        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "pending", payment.reload.status
      end

      test "Step 2.4: webhook currency mismatch flags payment_requires_review and refuses confirmation" do
        rzp_order_id = "order_test_wh9"
        payment = create_pending_payment(@order, rzp_order_id)

        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id, currency: "EUR")
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        post api_v1_payments_webhook_url,
             params: raw_body,
             headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "currency_mismatch", json["status"]

        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "pending", payment.reload.status
      end

      test "Step 2.4: database error in webhook rolls back and returns 500 for gateway retry" do
        rzp_order_id = "order_test_wh10"
        create_pending_payment(@order, rzp_order_id)
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id)
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        # Force a database failure during transaction processing
        ActiveRecord::Base.stub(:transaction, ->(*) { raise ActiveRecord::StatementInvalid, "DB Connection lost" }) do
          post api_v1_payments_webhook_url,
               params: raw_body,
               headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

          assert_response :internal_server_error
          json = JSON.parse(response.body)
          assert_equal "Webhook processing error", json["error"]
          assert_equal "pending", @order.reload.status
        end
      end

      test "Step 2.4: concurrent webhook requests raising RecordNotUnique return already_processed" do
        rzp_order_id = "order_test_wh_concurrent"
        create_pending_payment(@order, rzp_order_id)
        payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id, event_id: "evt_race_001")
        raw_body = payload.to_json
        sig = webhook_signature(raw_body)

        PaymentEvent.stub(:create!, ->(*) { raise ActiveRecord::RecordNotUnique, "PG::UniqueViolation" }) do
          post api_v1_payments_webhook_url,
               params: raw_body,
               headers: { "X-Razorpay-Signature" => sig, "CONTENT_TYPE" => "application/json" }

          assert_response :ok
          json = JSON.parse(response.body)
          assert_equal "already_processed", json["status"]
        end
      end

      test "Step 2.4: error responses never include Razorpay key secret or webhook secret" do
        post api_v1_payments_webhook_url,
             params: "{}",
             headers: { "X-Razorpay-Signature" => "bad_sig", "CONTENT_TYPE" => "application/json" }

        assert_response :unauthorized
        assert_not_includes response.body, FakeRazorpayGateway::KEY_SECRET
        assert_not_includes response.body, FakeRazorpayGateway::WEBHOOK_SECRET
      end

      # =============================================================
      # Audit & Admin Recovery: POST /api/v1/payments/refund
      # =============================================================
      test "Admin refund: successfully refunds completed payment and updates order payment_status" do
        admin_headers = auth_headers_for(@admin)
        rzp_order_id = "order_test_rf1"
        payment = create_pending_payment(@order, rzp_order_id)
        payment.mark_completed!({ "id" => "pay_test_rf1" })
        @order.update!(status: "payment_requires_review", payment_status: "paid")

        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: "rfnd_success_key_1",
          reason: "Late payment resolved via full refund"
        }, headers: admin_headers, as: :json

        assert_response :ok
        json = JSON.parse(response.body)
        assert_equal "refunded", json["data"]["payment_status"]
        assert_not_nil json["data"]["refund_id"]

        assert_equal "refunded", payment.reload.status
        assert_equal "refunded", @order.reload.payment_status

        # Verify RefundOperation record was created and marked processed
        refund_op = payment.refund_operations.last
        assert_not_nil refund_op
        assert_equal "processed", refund_op.status
        assert_equal json["data"]["refund_id"], refund_op.gateway_refund_id
      end

      test "Admin refund: returns 400 Bad Request when Idempotency-Key is missing" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_missing_key")
        payment.mark_completed!({ "id" => "pay_test_missing_key" })

        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          reason: "No key provided"
        }, headers: admin_headers, as: :json

        assert_response :bad_request
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "idempotency"
      end

      test "Admin refund: returns 422 Unprocessable Entity when Idempotency-Key is invalid format" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_invalid_key")
        payment.mark_completed!({ "id" => "pay_test_invalid_key" })

        # Too short (< 10 chars, Razorpay min length)
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: "short_9ch"
        }, headers: admin_headers, as: :json
        assert_response :unprocessable_entity

        # Invalid characters (spaces, special chars)
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: "invalid key with spaces!"
        }, headers: admin_headers, as: :json
        assert_response :unprocessable_entity
      end

      test "Admin refund: gateway status pending returns 202 Accepted and retains submitted state" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_rf_pending")
        payment.mark_completed!({ "id" => "pay_test_rf_pending" })
        idempotency_key = "rfnd_pending_test_key"

        pending_gateway = Object.new
        def pending_gateway.refund_payment(*)
          { "id" => "rfnd_gw_pending_123", "status" => "pending", "amount" => 100000 }
        end

        RazorpayGateway.stub(:for_store, pending_gateway) do
          post api_v1_payments_refund_url, params: {
            payment_id: payment.id,
            idempotency_key: idempotency_key
          }, headers: admin_headers, as: :json

          assert_response :accepted
          json = JSON.parse(response.body)
          assert_equal "accepted", json["message"]
          assert_equal "submitted", json["data"]["operation_status"]

          op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
          assert_equal "submitted", op.status
          assert_equal "rfnd_gw_pending_123", op.gateway_refund_id
        end
      end

      test "Admin refund: retries with identical idempotency_key are idempotent and reuse existing record" do
        admin_headers = auth_headers_for(@admin)
        rzp_order_id = "order_test_rf_idem"
        payment = create_pending_payment(@order, rzp_order_id)
        capture_payment!(payment, "pay_test_rf_idem")
        idempotency_key = "rfnd_idem_unique_123"

        # Attempt 1
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: idempotency_key,
          reason: "Customer requested return"
        }, headers: admin_headers, as: :json

        assert_response :ok
        data1 = JSON.parse(response.body)["data"]
        assert_equal false, data1["is_reused"]
        refund_id = data1["refund_id"]
        assert_equal 1, payment.refund_operations.count

        # Attempt 2 (retry with same key)
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: idempotency_key,
          reason: "Customer requested return"
        }, headers: admin_headers, as: :json

        assert_response :ok
        data2 = JSON.parse(response.body)["data"]
        assert_equal true, data2["is_reused"]
        assert_equal refund_id, data2["refund_id"]
        assert_equal 1, payment.refund_operations.count
      end

      test "Admin refund: retrying same idempotency_key with altered amount is rejected with 422" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_rf_alter")
        capture_payment!(payment, "pay_test_rf_alter")
        idempotency_key = "rfnd_idem_alter_amount"

        # Attempt 1: ₹40 refund
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          amount: 40.0,
          idempotency_key: idempotency_key
        }, headers: admin_headers, as: :json
        assert_response :ok

        # Attempt 2: Same key, altered amount ₹50
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          amount: 50.0,
          idempotency_key: idempotency_key
        }, headers: admin_headers, as: :json
        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"], "cannot alter amount"
      end

      test "Admin refund: preserves shipped order status and distinguishes from payment status" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_rf_shipped")
        payment.mark_completed!({ "id" => "pay_test_rf_shipped" })
        # Fixture setup: jump straight to a shipped, paid order (bypasses lifecycle validation).
        @order.update_columns(status: "shipped", payment_status: "paid")

        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: "rfnd_shipped_order_key",
          reason: "Damaged item partial return"
        }, headers: admin_headers, as: :json

        assert_response :ok
        # Order status must remain shipped, NOT reverted to cancelled!
        assert_equal "shipped", @order.reload.status
        assert_equal "refunded", @order.payment_status
      end

      test "Admin refund: gateway timeout marks RefundOperation as reconciliation_needed" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_rf_timeout")
        payment.mark_completed!({ "id" => "pay_test_rf_timeout" })
        idempotency_key = "rfnd_timeout_test_key"

        # Simulate timeout on gateway call
        timeout_gateway = Object.new
        def timeout_gateway.refund_payment(*); raise Timeout::Error, "Execution expired"; end
        RazorpayGateway.stub(:for_store, timeout_gateway) do
          post api_v1_payments_refund_url, params: {
            payment_id: payment.id,
            idempotency_key: idempotency_key
          }, headers: admin_headers, as: :json

          assert_response :service_unavailable
          op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
          assert_not_nil op
          assert_equal "reconciliation_needed", op.status
        end
      end

      test "Admin refund: rejected for customer or unauthenticated request" do
        customer_headers = auth_headers_for(@user)
        payment = create_pending_payment(@order, "order_test_rf2")
        payment.mark_completed!({ "id" => "pay_test_rf2" })

        # Customer attempt
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id
        }, headers: customer_headers, as: :json
        assert_response :forbidden

        # Unauthenticated attempt
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id
        }, as: :json
        assert_response :unauthorized
      end

      test "Admin refund: cannot refund pending or uncompleted payments" do
        admin_headers = auth_headers_for(@admin)
        payment = create_pending_payment(@order, "order_test_rf3")

        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          idempotency_key: "rfnd_key_pending_payment"
        }, headers: admin_headers, as: :json

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert_includes json["error"].downcase, "only completed"
      end

      test "Admin refund: multiple partial refunds with identical amounts with distinct keys execute separately" do
        admin_headers = auth_headers_for(@admin)
        rzp_order_id = "order_test_rf_multi"
        payment = create_pending_payment(@order, rzp_order_id)
        payment.mark_completed!({ "id" => "pay_test_rf_multi" })
        @order.update!(status: "confirmed", payment_status: "paid")

        # First ₹20 refund
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          amount: 20.0,
          idempotency_key: "rfnd_multi_partial_key_1",
          reason: "Damaged item 1"
        }, headers: admin_headers, as: :json
        assert_response :ok
        d1 = JSON.parse(response.body)["data"]
        assert_equal false, d1["is_reused"]
        op1_id = d1["refund_id"]

        # Second ₹20 refund (same amount, distinct idempotency_key)
        post api_v1_payments_refund_url, params: {
          payment_id: payment.id,
          amount: 20.0,
          idempotency_key: "rfnd_multi_partial_key_2",
          reason: "Damaged item 2"
        }, headers: admin_headers, as: :json
        assert_response :ok
        d2 = JSON.parse(response.body)["data"]
        assert_equal false, d2["is_reused"]
        op2_id = d2["refund_id"]

        refute_equal op1_id, op2_id
        refute_equal d1["idempotency_key"], d2["idempotency_key"]
        assert_equal 2, payment.reload.refund_operations.count
        assert_equal 40.0, payment.total_refunded_amount.to_f
        assert_equal (@order.total - 40.0).to_f, payment.remaining_refundable_amount.to_f
        assert_equal "partially_refunded", payment.status
      end

      test "Webhooks: refund.processed correlates by notes.idempotency_key when gateway_refund_id is not yet set" do
        payment = create_pending_payment(@order, "order_wh_corr_1")
        capture_payment!(payment, "pay_wh_corr_1")
        refund_intent_key = "rfnd_intent_wh_corr_#{SecureRandom.hex(6)}"

        # Operation created in submitted state with NO gateway_refund_id yet
        refund_op = payment.refund_operations.create!(
          amount: 300.0,
          currency: "INR",
          status: "submitted",
          idempotency_key: refund_intent_key
        )

        gw_refund_id = "rfnd_rzp_corr_#{SecureRandom.hex(4)}"
        wh_payload = {
          "entity" => "event",
          "event" => "refund.processed",
          "event_id" => "evt_wh_corr_#{SecureRandom.hex(4)}",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference
              }
            },
            "refund" => {
              "entity" => {
                "id" => gw_refund_id,
                "payment_id" => payment.gateway_payment_id,
                "amount" => 30000,
                "status" => "processed",
                "notes" => {
                  "idempotency_key" => refund_intent_key
                }
              }
            }
          }
        }.to_json

        wh_sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, wh_payload)
        post api_v1_payments_webhook_url,
             params: wh_payload,
             headers: { "X-Razorpay-Signature" => wh_sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        refund_op.reload
        assert_equal "processed", refund_op.status
        assert_equal gw_refund_id, refund_op.gateway_refund_id
      end

      test "Webhooks: refund.processed ingests external gateway refund directly created in dashboard" do
        payment = create_pending_payment(@order, "order_wh_ext_1")
        capture_payment!(payment, "pay_wh_ext_1")

        gw_ext_refund_id = "rfnd_ext_dashboard_#{SecureRandom.hex(4)}"
        wh_payload = {
          "entity" => "event",
          "event" => "refund.processed",
          "event_id" => "evt_wh_ext_#{SecureRandom.hex(4)}",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference
              }
            },
            "refund" => {
              "entity" => {
                "id" => gw_ext_refund_id,
                "payment_id" => payment.gateway_payment_id,
                "amount" => 50000,
                "status" => "processed",
                "notes" => { "refund_reason" => "Razorpay Dashboard initiated refund" }
              }
            }
          }
        }.to_json

        wh_sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, wh_payload)
        post api_v1_payments_webhook_url,
             params: wh_payload,
             headers: { "X-Razorpay-Signature" => wh_sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        ext_op = payment.refund_operations.find_by(gateway_refund_id: gw_ext_refund_id)
        assert_not_nil ext_op
        assert_equal "processed", ext_op.status
        assert_equal 500.0, ext_op.amount.to_f
        assert_match(/^ext_rfnd_/, ext_op.idempotency_key)
        assert_equal 500.0, payment.reload.total_refunded_amount.to_f
      end

      test "Webhooks: refund.failed for unmatched refund does not mutate unrelated pending operations" do
        payment = create_pending_payment(@order, "order_wh_unmatched_fail")
        payment.mark_completed!({ "id" => "pay_wh_unmatched_fail" })

        # Existing pending refund
        existing_op = payment.refund_operations.create!(
          amount: 250.0,
          currency: "INR",
          status: "submitted",
          idempotency_key: "pending_unrelated_op"
        )

        wh_payload = {
          "entity" => "event",
          "event" => "refund.failed",
          "event_id" => "evt_wh_fail_#{SecureRandom.hex(4)}",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference
              }
            },
            "refund" => {
              "entity" => {
                "id" => "rfnd_completely_unknown_999",
                "payment_id" => payment.gateway_payment_id,
                "amount" => 25000,
                "error_description" => "Bank declined refund",
                "notes" => {}
              }
            }
          }
        }.to_json

        wh_sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, wh_payload)
        post api_v1_payments_webhook_url,
             params: wh_payload,
             headers: { "X-Razorpay-Signature" => wh_sig, "CONTENT_TYPE" => "application/json" }

        assert_response :ok
        # existing_op must NOT have been mutated!
        existing_op.reload
        assert_equal "submitted", existing_op.status
      end

      test "RazorpayGateway: refund_payment passes X-Refund-Idempotency header during HTTP call" do
        gw = RazorpayGateway.new(
          key_id: "rzp_live_fake123",
          key_secret: "secret123",
          webhook_secret: "whsec123"
        )

        captured_headers = nil
        mock_response = OpenStruct.new(
          code: 200,
          body: { "id" => "rfnd_hdr_test_1", "amount" => 10000, "status" => "processed" }.to_json
        )

        HTTParty.stub(:post, ->(url, options) {
          captured_headers = options[:headers]
          mock_response
        }) do
          gw.refund_payment(
            payment_id: "pay_hdr_123",
            amount_paise: 10000,
            idempotency_key: "idem_hdr_key_456"
          )
        end

        assert_not_nil captured_headers
        assert_equal "idem_hdr_key_456", captured_headers["X-Refund-Idempotency"]
      end

      # =============================================================
      # Concurrency & Lock Ordering Verification
      # =============================================================
      test "Lock ordering: concurrent verification and webhook requests do not deadlock" do
        rzp_order_id = "order_test_lock1"
        rzp_payment_id = "pay_test_lock1"
        payment = create_pending_payment(@order, rzp_order_id)

        valid_chk_sig = checkout_signature(rzp_order_id, rzp_payment_id)
        wh_payload = webhook_payload(event: "payment.captured", order_id: rzp_order_id, payment_id: rzp_payment_id)
        raw_body = wh_payload.to_json
        valid_wh_sig = webhook_signature(raw_body)

        # Thread 1: verify; Thread 2: webhook
        t1 = Thread.new do
          post api_v1_payments_verify_url, params: {
            order_id: @order.id,
            razorpay_order_id: rzp_order_id,
            razorpay_payment_id: rzp_payment_id,
            razorpay_signature: valid_chk_sig
          }, headers: @headers, as: :json
        end

        t2 = Thread.new do
          post api_v1_payments_webhook_url,
               params: raw_body,
               headers: { "X-Razorpay-Signature" => valid_wh_sig, "CONTENT_TYPE" => "application/json" }
        end

        [t1, t2].each(&:join)

        # Order must be confirmed and paid exactly once with no deadlock
        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", payment.reload.status
      end

      # =============================================================
      # TENANT CONTEXT & CROSS-TENANT PAYMENTS REGRESSION TESTS
      # =============================================================

      def create_store_product(store, price: 50.0)
        cat = Category.create!(name: "Store #{store.id} Cat", organization: store, is_active: true)
        prod = Product.new(name: "Store #{store.id} Prod", organization: store, category: cat, status: "active")
        variant = prod.variants.build(sku: "SKU-#{store.id}-#{SecureRandom.hex(4)}", name: "Var", price: price, stock: 10)
        prod.save!
        [prod, variant]
      end

      test "cross-tenant payment creation is rejected with 404 Not Found" do
        other_store = Organization.create!(
          name: "Other Payment Store",
          slug: "other-payment-store",
          is_active: true,
          status: "published"
        )
        other_prod, other_var = create_store_product(other_store)
        other_guest_user = User.create!(
          name: "Other Payment Guest",
          email_address: "guest-orders+#{other_store.slug}@example.local",
          password: "Password123!",
          role: :customer,
          organization: other_store
        )
        other_order = Order.create!(
          user: other_guest_user,
          organization: other_store,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_order.order_items.create!(
          product_id: other_prod.id,
          product_variant_id: other_var.id,
          product_name: other_prod.name,
          price: 50.0,
          quantity: 1
        )
        other_token = other_order.raw_guest_token

        # Attempt to create payment order on default store (@org) for other_store's order
        post api_v1_payments_create_order_url,
             params: { order_id: other_order.id },
             headers: { "X-Guest-Order-Token" => other_token },
             as: :json

        assert_response :not_found
        json = JSON.parse(response.body)
        assert_equal "Order not found", json["error"]
      end

      test "cross-tenant payment verification is rejected with 403 Forbidden" do
        other_store = Organization.create!(
          name: "Other Payment Store 2",
          slug: "other-payment-store-2",
          is_active: true,
          status: "published"
        )
        other_prod, other_var = create_store_product(other_store)
        other_guest_user = User.create!(
          name: "Other Payment Guest 2",
          email_address: "guest-orders+#{other_store.slug}@example.local",
          password: "Password123!",
          role: :customer,
          organization: other_store
        )
        other_order = Order.create!(
          user: other_guest_user,
          organization: other_store,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_order.order_items.create!(
          product_id: other_prod.id,
          product_variant_id: other_var.id,
          product_name: other_prod.name,
          price: 50.0,
          quantity: 1
        )
        other_token = other_order.raw_guest_token

        rzp_order_id = "order_cross_tenant_v1"
        rzp_payment_id = "pay_cross_tenant_p1"
        create_pending_payment(other_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        # Attempt verification on default store (@org) without specifying other_store slug
        post api_v1_payments_verify_url,
             params: {
               order_id: other_order.id,
               razorpay_order_id: rzp_order_id,
               razorpay_payment_id: rzp_payment_id,
               razorpay_signature: valid_sig
             },
             headers: { "X-Guest-Order-Token" => other_token },
             as: :json

        assert_response :forbidden
        json = JSON.parse(response.body)
        assert_equal "Not authorized to access this order", json["error"]
      end

      test "missing tenant context causes payment creation to fail closed with 404" do
        guest_user = User.create!(
          name: "Guest Cust",
          email_address: "guest-orders+#{@org.slug}@example.local",
          password: "Password123!",
          role: :customer,
          organization: @org
        )
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 50.0,
          quantity: 1
        )
        valid_token = guest_order.raw_guest_token

        without_tenant do
          Organization.stub(:current_store, nil) do
            post api_v1_payments_create_order_url,
                 params: { order_id: guest_order.id },
                 headers: { "X-Guest-Order-Token" => valid_token },
                 as: :json

            assert_response :not_found
            json = JSON.parse(response.body)
            assert_equal "Order not found", json["error"]
          end
        end
      end

      test "missing tenant context causes payment verification to fail closed with 403" do
        guest_user = User.create!(
          name: "Guest Cust 2",
          email_address: "guest-orders+#{@org.slug}@example.local",
          password: "Password123!",
          role: :customer,
          organization: @org
        )
        guest_order = Order.create!(
          user: guest_user,
          organization: @org,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        guest_order.order_items.create!(
          product_id: @product.id,
          product_variant_id: @variant.id,
          product_name: @product.name,
          price: 50.0,
          quantity: 1
        )
        valid_token = guest_order.raw_guest_token

        rzp_order_id = "order_missing_ctx_v1"
        rzp_payment_id = "pay_missing_ctx_p1"
        create_pending_payment(guest_order, rzp_order_id)
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        without_tenant do
          Organization.stub(:current_store, nil) do
            post api_v1_payments_verify_url,
                 params: {
                   order_id: guest_order.id,
                   razorpay_order_id: rzp_order_id,
                   razorpay_payment_id: rzp_payment_id,
                   razorpay_signature: valid_sig
                 },
                 headers: { "X-Guest-Order-Token" => valid_token },
                 as: :json

            assert_response :forbidden
            json = JSON.parse(response.body)
            assert_equal "Not authorized to access this order", json["error"]
          end
        end
      end

      test "payment creation and verification succeed when store slug matches target store" do
        other_store = Organization.create!(
          name: "Target Store 3",
          slug: "target-store-3",
          is_active: true,
          status: "published"
        )
        other_prod, other_var = create_store_product(other_store)
        other_guest_user = User.create!(
          name: "Target Guest 3",
          email_address: "guest-orders+#{other_store.slug}@example.local",
          password: "Password123!",
          role: :customer,
          organization: other_store
        )
        other_order = Order.create!(
          user: other_guest_user,
          organization: other_store,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: "{}"
        )
        other_order.order_items.create!(
          product_id: other_prod.id,
          product_variant_id: other_var.id,
          product_name: other_prod.name,
          price: 50.0,
          quantity: 1
        )
        other_token = other_order.raw_guest_token

        # 1. Create payment with matching X-Store-Slug
        post api_v1_payments_create_order_url,
             params: { order_id: other_order.id },
             headers: {
               "X-Store-Slug" => other_store.slug,
               "X-Guest-Order-Token" => other_token
             },
             as: :json

        assert_response :created
        pay_data = JSON.parse(response.body)["data"]
        rzp_order_id = pay_data["razorpay_order_id"]
        assert_not_nil rzp_order_id

        # 2. Verify payment with matching X-Store-Slug
        rzp_payment_id = "pay_target_3_p1"
        valid_sig = checkout_signature(rzp_order_id, rzp_payment_id)

        post api_v1_payments_verify_url,
             params: {
               order_id: other_order.id,
               razorpay_order_id: rzp_order_id,
               razorpay_payment_id: rzp_payment_id,
               razorpay_signature: valid_sig
             },
             headers: {
               "X-Store-Slug" => other_store.slug,
               "X-Guest-Order-Token" => other_token
             },
             as: :json

        assert_response :ok
        assert_equal "confirmed", other_order.reload.status
        assert_equal "paid", other_order.payment_status
      end
    end
  end
end
