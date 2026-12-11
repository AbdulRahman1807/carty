require "test_helper"

module Api
  module V1
    # Blocker 7: an order must only be confirmed once the gateway reports the payment CAPTURED,
    # not merely when the client presents a valid (authorization-only) checkout signature.
    class PaymentCaptureVerificationTest < ActionDispatch::IntegrationTest
      setup do
        @user = users(:customer)
        @org = organizations(:default)
        @product = products(:tshirt)
        @variant = product_variants(:tshirt_medium)
        @headers = auth_headers_for(@user)

        @order = Order.create!(user: @user, organization: @org, status: "pending", payment_status: "unpaid", shipping_address: "{}")
        @order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name, price: 50.0, quantity: 2)
        @order.reload
        @order.update_columns(total: 100.0, subtotal: 100.0) if @order.total.to_d <= 0
        @payment = @order.payments.create!(provider: "razorpay", payment_reference: "order_cap_1", amount: @order.total, currency: "INR", status: "pending")
        @calls = []
      end

      # Real gateway whose HTTP calls are replaced. `fetch` may be a single
      # response or an array returned in sequence; `capture` may be a response or an exception.
      def fake_gateway(fetch: nil, capture: nil, fetch_error: nil)
        gw = RazorpayGateway.new(key_id: FakeRazorpayGateway::KEY_ID, key_secret: FakeRazorpayGateway::KEY_SECRET, webhook_secret: FakeRazorpayGateway::WEBHOOK_SECRET)
        calls = @calls
        fetches = Array.wrap(fetch).dup
        gw.define_singleton_method(:fetch_payment) do |id|
          calls << [:fetch, id]
          raise fetch_error if fetch_error

          OpenStruct.new(to_h: fetches.size > 1 ? fetches.shift : fetches.first)
        end
        gw.define_singleton_method(:capture_payment) do |payment_id:, amount_paise:, currency:|
          calls << [:capture, payment_id, amount_paise, currency]
          raise capture if capture.is_a?(Exception)

          OpenStruct.new(to_h: capture)
        end
        gw
      end

      def entity(status, **overrides)
        { "id" => "pay_cap_1", "status" => status, "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR" }.merge(overrides.transform_keys(&:to_s))
      end

      def captured_webhook!(payment_id: "pay_cap_1", order_id: "order_cap_1", amount: paise, event_id: "evt_#{SecureRandom.hex(6)}")
        raw = {
          "event" => "payment.captured", "event_id" => event_id,
          "payload" => { "payment" => { "entity" => { "id" => payment_id, "order_id" => order_id, "amount" => amount, "currency" => "INR", "status" => "captured" } } },
        }.to_json
        sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw)
        post "/api/v1/payments/webhook", params: raw, headers: { "X-Razorpay-Signature" => sig, "Content-Type" => "application/json" }
      end

      def verify!(gateway)
        sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::KEY_SECRET, "order_cap_1|pay_cap_1")
        RazorpayGateway.stub(:for_store, gateway) do
          post "/api/v1/payments/verify",
               params: { razorpay_order_id: "order_cap_1", razorpay_payment_id: "pay_cap_1", razorpay_signature: sig },
               headers: @headers, as: :json
        end
      end

      def paise = (@payment.amount.to_d * 100).round.to_i

      test "an invalid checkout signature is rejected without touching the payment" do
        post "/api/v1/payments/verify",
             params: { razorpay_order_id: "order_cap_1", razorpay_payment_id: "pay_cap_1", razorpay_signature: "forged" },
             headers: @headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "pending", @payment.reload.status
        assert_equal "pending", @order.reload.status
      end

      test "captured payment confirms the order" do
        verify!(fake_gateway(fetch: { "id" => "pay_cap_1", "status" => "captured", "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR" }))

        assert_response :success
        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
        assert_equal "completed", @payment.reload.status
      end

      test "authorized-only payment is captured for the expected amount, then confirmed" do
        gw = fake_gateway(
          fetch: { "id" => "pay_cap_1", "status" => "authorized", "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR" },
          capture: { "id" => "pay_cap_1", "status" => "captured", "amount" => paise, "currency" => "INR" }
        )
        verify!(gw)

        assert_response :success
        assert_includes @calls, [:capture, "pay_cap_1", paise, "INR"]
        assert_equal "confirmed", @order.reload.status
      end

      test "payment not yet captured returns 202 processing and leaves the order pending" do
        verify!(fake_gateway(fetch: { "id" => "pay_cap_1", "status" => "created", "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR" }))

        assert_response :accepted
        assert_equal true, response.parsed_body.dig("data", "processing")
        assert_equal "pending", @order.reload.status
        assert_equal "unpaid", @order.payment_status
        assert_equal "pending", @payment.reload.status
      end

      # F33: a customer charged but not yet confirmed must not be offered a second payment, on any
      # device or after a reload, until the bank's answer arrives.
      test "a payment the bank is still confirming is shown on the order, and no second payment can start" do
        get "/api/v1/orders/#{@order.id}", headers: @headers
        assert_equal false, response.parsed_body.dig("data", "payment_awaiting_capture")

        verify!(fake_gateway(fetch: entity("authorized"), capture: RazorpayGateway::ServerError.new("502")))
        assert_response :accepted

        get "/api/v1/orders/#{@order.id}", headers: @headers
        assert_equal true, response.parsed_body.dig("data", "payment_awaiting_capture")
        get "/api/v1/orders", headers: @headers
        listed = response.parsed_body.dig("data", "data").find { |order| order["id"] == @order.id }
        assert_equal true, listed["payment_awaiting_capture"]

        RazorpayGateway.stub(:for_store, fake_gateway) do
          post "/api/v1/payments/create_order", params: { order_id: @order.id }, headers: @headers, as: :json
        end
        assert_response :conflict
        assert_match(/still being confirmed/, response.parsed_body["error"])

        captured_webhook!
        get "/api/v1/orders/#{@order.id}", headers: @headers
        assert_equal false, response.parsed_body.dig("data", "payment_awaiting_capture")
        assert_equal "paid", response.parsed_body.dig("data", "payment_status")
      end

      test "gateway outage never confirms the order" do
        verify!(fake_gateway(fetch_error: RazorpayGateway::NetworkTimeoutError.new("timeout")))

        assert_response :accepted
        assert_equal "pending", @order.reload.status
        assert_equal "pending", @payment.reload.status
      end

      test "amount mismatch flags the order for review instead of confirming" do
        verify!(fake_gateway(fetch: { "id" => "pay_cap_1", "status" => "captured", "order_id" => "order_cap_1", "amount" => paise - 100, "currency" => "INR" }))

        assert_response :success
        assert_equal true, response.parsed_body.dig("data", "requires_review")
        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "unpaid", @order.payment_status
      end

      test "gateway-reported failure marks the payment failed" do
        verify!(fake_gateway(fetch: { "id" => "pay_cap_1", "status" => "failed", "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR", "error_description" => "Bank declined" }))

        assert_response :unprocessable_entity
        assert_equal "failed", @payment.reload.status
        assert_equal "pending", @order.reload.status
      end

      test "gateway response missing amount or order is treated as a mismatch, never confirmed" do
        verify!(fake_gateway(fetch: { "id" => "pay_cap_1", "status" => "captured" }))

        assert_response :success
        assert_equal true, response.parsed_body.dig("data", "requires_review")
        assert_not_equal "confirmed", @order.reload.status
        assert_equal "pending", @payment.reload.status
      end

      test "gateway reporting a different payment id is a mismatch" do
        verify!(fake_gateway(fetch: entity("captured", id: "pay_someone_else")))
        assert_equal "payment_requires_review", @order.reload.status
      end

      test "capture timeout after a successful capture is reconciled by re-fetching" do
        gw = fake_gateway(fetch: [entity("authorized"), entity("captured")], capture: RazorpayGateway::NetworkTimeoutError.new("read timeout"))
        verify!(gw)

        assert_response :success
        assert_equal "confirmed", @order.reload.status
        assert_equal(1, @calls.count { |c| c.first == :capture })
      end

      test "a rejected duplicate capture (already captured) resolves to captured without a second capture" do
        already = RazorpayGateway::ClientError.new("This payment has already been captured", http_code: 400)
        verify!(fake_gateway(fetch: [entity("authorized"), entity("captured")], capture: already))

        assert_equal "confirmed", @order.reload.status
        assert_equal(1, @calls.count { |c| c.first == :capture })
      end

      test "capture failure with gateway still not captured leaves the order pending" do
        verify!(fake_gateway(fetch: [entity("authorized"), entity("authorized")], capture: RazorpayGateway::ServerError.new("502")))

        assert_response :accepted
        assert_equal "pending", @order.reload.status
        assert_equal "pending", @payment.reload.status
      end

      test "delayed payment.captured webhook recovers an order verify left pending" do
        verify!(fake_gateway(fetch: entity("created")))
        assert_response :accepted
        assert_equal "pending", @order.reload.status

        captured_webhook!
        assert_response :success
        assert_equal "confirmed", @order.reload.status
        assert_equal "completed", @payment.reload.status
        # Regression (live test-mode run): webhook-confirmed payments lost their Razorpay
        # payment id, so later refunds were sent against the order id.
        assert_equal "pay_cap_1", @payment.gateway_payment_id
        event = @order.order_fulfillment_events.order(:created_at).last
        assert_equal ["pending", "confirmed"], [event.from_status, event.to_status]
        assert_equal "webhook:payment.captured", event.metadata["source"]
      end

      test "verify-confirmed payments store the Razorpay payment id and a timeline entry" do
        verify!(fake_gateway(fetch: entity("captured")))
        assert_equal "pay_cap_1", @payment.reload.gateway_payment_id
        assert_equal "verify", @order.reload.order_fulfillment_events.order(:created_at).last.metadata["source"]
      end

      test "the real Razorpay webhook sequence (authorized, captured, order.paid) confirms once with the payment id" do
        raw = lambda do |event, eid|
          { "entity" => "event", "account_id" => "acc_test", "event" => event, "contains" => %w[payment order], "event_id" => eid,
            "payload" => { "payment" => { "entity" => entity(event == "payment.authorized" ? "authorized" : "captured") },
                           "order" => { "entity" => { "id" => "order_cap_1", "status" => "paid" } }, },
            "created_at" => Time.current.to_i, }.to_json
        end
        %w[payment.authorized payment.captured order.paid].each_with_index do |ev, i|
          body = raw.call(ev, "evt_seq_#{i}")
          post "/api/v1/payments/webhook", params: body,
               headers: { "X-Razorpay-Signature" => OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, body), "Content-Type" => "application/json" }
          assert_response :success
        end

        assert_equal %w[capture_enqueued completed already_completed], PaymentEvent.where(payment_id: @payment.id).order(:created_at).pluck(:status)
        assert_equal "pay_cap_1", @payment.reload.gateway_payment_id
        assert_equal "confirmed", @order.reload.status
      end

      test "webhook first, then verify: second arrival is a no-op with a single confirmation email" do
        captured_webhook!
        verify!(fake_gateway(fetch: entity("captured")))
        sent = enqueued_jobs.select { |j| j["job_class"] == "NotificationJob" }.map { |j| j["arguments"].first }
        assert_equal 1, sent.count("order_confirmation"), "one confirmation email"
        assert_equal 1, sent.count("staff_new_order"), "one new-order alert to staff"
        assert_response :success
        assert_equal "confirmed", @order.reload.status
        assert_equal 1, @order.payments.where(status: "completed").count
      end

      test "replayed webhook event is idempotent" do
        captured_webhook!(event_id: "evt_replay")
        captured_webhook!(event_id: "evt_replay")
        assert_equal "already_processed", response.parsed_body["status"]
        assert_equal "confirmed", @order.reload.status
      end

      test "webhook with missing amount flags review instead of confirming" do
        captured_webhook!(amount: nil)
        assert_equal "payment_requires_review", @order.reload.status
        assert_equal "pending", @payment.reload.status
      end

      test "a second captured payment for an already-paid order is flagged as a duplicate" do
        captured_webhook!
        assert_equal "confirmed", @order.reload.status

        second = @order.payments.create!(provider: "razorpay", payment_reference: "order_cap_2", amount: @order.total, currency: "INR", status: "pending")
        captured_webhook!(payment_id: "pay_cap_2", order_id: "order_cap_2")

        # The order was legitimately paid by the first payment: it keeps being fulfilled.
        assert_equal "confirmed", @order.reload.status
        assert_equal "paid", @order.payment_status
        second.reload
        assert_equal "completed", second.status
        assert_equal @payment.id, second.duplicate_of_payment_id
        assert second.requires_manual_review
        assert_equal "duplicate_payment", second.gateway_response["review_reason"]
        assert_nil @payment.reload.duplicate_of_payment_id
      end

      test "payment.authorized webhook enqueues a capture job" do
        raw = {
          "event" => "payment.authorized", "event_id" => "evt_auth_1",
          "payload" => { "payment" => { "entity" => { "id" => "pay_cap_1", "order_id" => "order_cap_1", "amount" => paise, "currency" => "INR", "status" => "authorized" } } },
        }.to_json
        sig = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw)

        assert_enqueued_with(job: CapturePaymentJob, args: [@payment.id, "pay_cap_1"]) do
          post "/api/v1/payments/webhook", params: raw, headers: { "X-Razorpay-Signature" => sig, "Content-Type" => "application/json" }
        end
        assert_response :success
        assert_equal "pending", @order.reload.status
      end
    end
  end
end
