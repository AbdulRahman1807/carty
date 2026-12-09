# test/services/razorpay_gateway_http_test.rb
# frozen_string_literal: true

require "test_helper"

# How the real RazorpayGateway turns HTTP outcomes into errors. The rest of the suite runs on
# FakeRazorpayGateway, so these tests build the real class and stub HTTParty underneath it.
class RazorpayGatewayHttpTest < ActiveSupport::TestCase
  setup do
    @gateway = RazorpayGateway.new(key_id: "rzp_test_fakekey", key_secret: "fakesecret", webhook_secret: "fakewebhook")
  end

  def http_response(code, body)
    OpenStruct.new(code: code, body: body.is_a?(String) ? body : body.to_json)
  end

  def error_body(description)
    { "error" => { "code" => "BAD_REQUEST_ERROR", "description" => description } }
  end

  # ---------------------------------------------------------------------------
  # Status code -> error class (shared by every call)
  # ---------------------------------------------------------------------------

  STATUS_ERRORS = {
    429 => RazorpayGateway::RateLimitedError,
    408 => RazorpayGateway::GatewayTimeoutError,
    409 => RazorpayGateway::ConflictError,
    400 => RazorpayGateway::ClientError,
    401 => RazorpayGateway::ClientError,
    404 => RazorpayGateway::ClientError,
    422 => RazorpayGateway::ClientError,
    500 => RazorpayGateway::ServerError,
    503 => RazorpayGateway::ServerError,
    302 => RazorpayGateway::GatewayError,
  }.freeze

  STATUS_ERRORS.each do |code, error_class|
    test "an HTTP #{code} from the gateway raises #{error_class.name.demodulize} with the code and the gateway's reason" do
      HTTParty.stub(:get, ->(*, **) { http_response(code, error_body("Reason from Razorpay")) }) do
        error = assert_raises(error_class) { @gateway.fetch_payment("pay_1") }
        assert_equal code, error.http_code
        assert_includes error.message, "Failed to fetch payment"
        assert_includes error.message, "Reason from Razorpay"
        assert_equal "Reason from Razorpay", error.error_data.dig("error", "description")
      end
    end
  end

  test "a failure whose body is not JSON still raises the right error, with a generic reason" do
    {
      429 => [RazorpayGateway::RateLimitedError, "Rate limit exceeded"],
      408 => [RazorpayGateway::GatewayTimeoutError, "Gateway request timeout"],
      409 => [RazorpayGateway::ConflictError, "Gateway conflict"],
      400 => [RazorpayGateway::ClientError, "Gateway error (code: 400)"],
      502 => [RazorpayGateway::ServerError, "Gateway server error (code: 502)"],
      302 => [RazorpayGateway::GatewayError, "Gateway error (code: 302)"],
    }.each do |code, (error_class, reason)|
      HTTParty.stub(:get, ->(*, **) { http_response(code, "<html>upstream error</html>") }) do
        error = assert_raises(error_class) { @gateway.fetch_payment("pay_1") }
        assert_includes error.message, reason, "HTTP #{code}"
        assert_nil error.error_data
      end
    end
  end

  test "a failure whose JSON has no description gets a generic reason" do
    HTTParty.stub(:get, ->(*, **) { http_response(500, { "error" => {} }) }) do
      error = assert_raises(RazorpayGateway::ServerError) { @gateway.fetch_payment("pay_1") }
      assert_includes error.message, "Gateway server error (code: 500)"
    end
  end

  test "a 2xx answer that is not a Razorpay entity is rejected as malformed, not trusted" do
    [
      "not json at all",
      { "status" => "processed" },
      [],
    ].each do |body|
      HTTParty.stub(:get, ->(*, **) { http_response(200, body) }) do
        error = assert_raises(RazorpayGateway::MalformedResponseError) { @gateway.fetch_payment("pay_1") }
        assert_equal 200, error.http_code
        assert_includes error.message, "malformed or missing entity ID"
      end
    end
  end

  test "keys and secrets that appear in a gateway error are filtered out of the message" do
    description = "Key rzp_test_AbCd123 with secret_Zz9 and key_live_Q1 was rejected"
    HTTParty.stub(:get, ->(*, **) { http_response(401, error_body(description)) }) do
      error = assert_raises(RazorpayGateway::ClientError) { @gateway.fetch_payment("pay_1") }
      assert_includes error.message, "[FILTERED_KEY]"
      assert_includes error.message, "[FILTERED_SECRET]"
      assert_no_match(/rzp_test_AbCd123|secret_Zz9|key_live_Q1/, error.message)
    end
  end

  test "the raw body quoted in a malformed-response error is filtered too" do
    HTTParty.stub(:get, ->(*, **) { http_response(200, "oops rzp_live_SECRETVALUE") }) do
      error = assert_raises(RazorpayGateway::MalformedResponseError) { @gateway.fetch_payment("pay_1") }
      assert_no_match(/SECRETVALUE/, error.message)
    end
  end

  # ---------------------------------------------------------------------------
  # create_order
  # ---------------------------------------------------------------------------

  test "create_order posts the amount in paise with basic auth and returns the order" do
    seen = nil
    HTTParty.stub(:post, ->(url, **opts) { seen = [url, opts]; http_response(200, { "id" => "order_1", "entity" => "order", "amount" => 50_000 }) }) do
      order = @gateway.create_order(amount_paise: 50_000, receipt: "rcpt_1")
      assert_equal "order_1", order.id
    end
    url, opts = seen
    assert_equal "https://api.razorpay.com/v1/orders", url
    assert_equal({ username: "rzp_test_fakekey", password: "fakesecret" }, opts[:basic_auth])
    assert_equal({ "amount" => 50_000, "currency" => "INR", "receipt" => "rcpt_1" }, JSON.parse(opts[:body]))
  end

  test "create_order refuses anything under 100 paise without calling Razorpay" do
    HTTParty.stub(:post, ->(*, **) { flunk "Razorpay must not be called" }) do
      assert_raises(RazorpayGateway::GatewayError) { @gateway.create_order(amount_paise: 99, receipt: "r") }
    end
  end

  test "create_order passes a gateway rejection through unchanged" do
    HTTParty.stub(:post, ->(*, **) { http_response(400, error_body("Amount exceeds maximum")) }) do
      error = assert_raises(RazorpayGateway::ClientError) { @gateway.create_order(amount_paise: 50_000, receipt: "r") }
      assert_includes error.message, "Amount exceeds maximum"
    end
  end

  test "create_order turns a network failure into a gateway error that does not leak the key" do
    HTTParty.stub(:post, ->(*, **) { raise SocketError, "getaddrinfo failed for rzp_test_LeakyKey" }) do
      error = assert_raises(RazorpayGateway::GatewayError) { @gateway.create_order(amount_paise: 50_000, receipt: "r") }
      assert_includes error.message, "Payment gateway unavailable"
      assert_no_match(/LeakyKey/, error.message)
      assert_not_kind_of RazorpayGateway::NetworkTimeoutError, error
    end
  end

  # ---------------------------------------------------------------------------
  # refund_payment
  # ---------------------------------------------------------------------------

  test "refund_payment sends the idempotency header, the amount in paise and the notes" do
    seen = nil
    HTTParty.stub(:post, ->(url, **opts) { seen = [url, opts]; http_response(200, { "id" => "rfnd_1", "entity" => "refund", "status" => "processed" }) }) do
      refund = @gateway.refund_payment(payment_id: "pay_9", amount_paise: 25_000, notes: { "refund_reason" => "Damaged" }, idempotency_key: "key-12345678")
      assert_equal "rfnd_1", refund.id
    end
    url, opts = seen
    assert_equal "https://api.razorpay.com/v1/payments/pay_9/refund", url
    assert_equal "key-12345678", opts[:headers]["X-Refund-Idempotency"]
    assert_equal({ "amount" => 25_000, "notes" => { "refund_reason" => "Damaged" } }, JSON.parse(opts[:body]))
  end

  test "refund_payment leaves the idempotency header and the amount out when they are not given" do
    seen = nil
    HTTParty.stub(:post, ->(_url, **opts) { seen = opts; http_response(200, { "id" => "rfnd_1", "entity" => "refund" }) }) do
      @gateway.refund_payment(payment_id: "pay_9")
    end
    assert_not seen[:headers].key?("X-Refund-Idempotency")
    assert_equal({}, JSON.parse(seen[:body]))
  end

  test "refund_payment needs a payment id" do
    assert_raises(RazorpayGateway::GatewayError) { @gateway.refund_payment(payment_id: "") }
  end

  test "refund_payment reports a network failure as a timeout so the caller keeps the refund for reconciliation" do
    [Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError].each do |failure|
      HTTParty.stub(:post, ->(*, **) { raise failure, "connection trouble rzp_test_K" }) do
        error = assert_raises(RazorpayGateway::NetworkTimeoutError) { @gateway.refund_payment(payment_id: "pay_9", amount_paise: 100) }
        assert_includes error.message, "network timeout"
        assert_no_match(/rzp_test_K/, error.message)
      end
    end
  end

  test "refund_payment wraps any other failure in a gateway error" do
    HTTParty.stub(:post, ->(*, **) { raise ArgumentError, "bad option" }) do
      error = assert_raises(RazorpayGateway::GatewayError) { @gateway.refund_payment(payment_id: "pay_9", amount_paise: 100) }
      assert_includes error.message, "Refund failed: bad option"
      assert_not_kind_of RazorpayGateway::NetworkTimeoutError, error
    end
  end

  # ---------------------------------------------------------------------------
  # fetch_refund, fetch_payment, capture_payment
  # ---------------------------------------------------------------------------

  test "fetch_refund reports a network failure as a timeout and anything else as a gateway error" do
    HTTParty.stub(:get, ->(*, **) { raise Timeout::Error, "slow" }) do
      assert_raises(RazorpayGateway::NetworkTimeoutError) { @gateway.fetch_refund("rfnd_1") }
    end
    HTTParty.stub(:get, ->(*, **) { raise ArgumentError, "bad option" }) do
      error = assert_raises(RazorpayGateway::GatewayError) { @gateway.fetch_refund("rfnd_1") }
      assert_includes error.message, "Fetch refund failed"
    end
  end

  test "fetch_payment reads the payment entity" do
    seen = nil
    HTTParty.stub(:get, ->(url, **) { seen = url; http_response(200, { "id" => "pay_1", "entity" => "payment", "status" => "captured" }) }) do
      assert_equal "captured", @gateway.fetch_payment("pay_1").status
    end
    assert_equal "https://api.razorpay.com/v1/payments/pay_1", seen
  end

  test "fetch_payment needs a payment id" do
    assert_raises(RazorpayGateway::GatewayError) { @gateway.fetch_payment("") }
  end

  test "fetch_payment reports a network failure as a timeout and anything else as a gateway error" do
    HTTParty.stub(:get, ->(*, **) { raise Errno::ECONNRESET }) do
      assert_raises(RazorpayGateway::NetworkTimeoutError) { @gateway.fetch_payment("pay_1") }
    end
    HTTParty.stub(:get, ->(*, **) { raise ArgumentError, "bad option" }) do
      error = assert_raises(RazorpayGateway::GatewayError) { @gateway.fetch_payment("pay_1") }
      assert_includes error.message, "Fetch payment failed"
    end
  end

  test "capture_payment posts the amount and currency" do
    seen = nil
    HTTParty.stub(:post, ->(url, **opts) { seen = [url, opts]; http_response(200, { "id" => "pay_1", "entity" => "payment", "status" => "captured" }) }) do
      assert_equal "captured", @gateway.capture_payment(payment_id: "pay_1", amount_paise: 12_300).status
    end
    url, opts = seen
    assert_equal "https://api.razorpay.com/v1/payments/pay_1/capture", url
    assert_equal({ "amount" => 12_300, "currency" => "INR" }, JSON.parse(opts[:body]))
  end

  test "capture_payment needs a payment id" do
    assert_raises(RazorpayGateway::GatewayError) { @gateway.capture_payment(payment_id: "", amount_paise: 100) }
  end

  test "capture_payment reports a network failure as a timeout and anything else as a gateway error" do
    HTTParty.stub(:post, ->(*, **) { raise SocketError, "dns" }) do
      assert_raises(RazorpayGateway::NetworkTimeoutError) { @gateway.capture_payment(payment_id: "pay_1", amount_paise: 100) }
    end
    HTTParty.stub(:post, ->(*, **) { raise ArgumentError, "bad option" }) do
      error = assert_raises(RazorpayGateway::GatewayError) { @gateway.capture_payment(payment_id: "pay_1", amount_paise: 100) }
      assert_includes error.message, "Capture payment failed"
    end
  end

  # ---------------------------------------------------------------------------
  # fetch_all_payment_refunds: the safety cap and transport failures
  # ---------------------------------------------------------------------------

  test "fetch_all_payment_refunds stops at the page cap and says the list may be incomplete" do
    calls = 0
    HTTParty.stub(:get, ->(*, **) { calls += 1; http_response(200, { "entity" => "collection", "items" => [{ "id" => "rfnd_#{calls}_a" }, { "id" => "rfnd_#{calls}_b" }] }) }) do
      result = @gateway.fetch_all_payment_refunds(payment_id: "pay_1", limit: 2, max_pages: 3)
      assert_not result.complete?
      assert result.safety_cap_reached?
      assert_equal :max_page_cap_reached, result.failure_reason
      assert_equal 3, result.page_count
      assert_equal 6, result.item_count
    end
    assert_equal 3, calls
  end

  test "fetch_all_payment_refunds returns what it had so far when a later page fails in transit" do
    calls = 0
    HTTParty.stub(:get, lambda { |*, **|
      calls += 1
      raise Timeout::Error, "slow" if calls == 2

      http_response(200, { "entity" => "collection", "items" => [{ "id" => "rfnd_1" }, { "id" => "rfnd_2" }] })
    }) do
      result = @gateway.fetch_all_payment_refunds(payment_id: "pay_1", limit: 2, max_pages: 5)
      assert_not result.complete?
      assert_not result.safety_cap_reached?
      assert_equal 2, result.page_count
      assert_equal %w[rfnd_1 rfnd_2], result.items.pluck("id")
      assert_includes result.failure_reason.to_s, "slow"
    end
  end

  test "fetch_payment_refunds_page needs a payment id" do
    assert_raises(RazorpayGateway::GatewayError) { @gateway.fetch_payment_refunds_page(payment_id: "", count: 10, skip: 0, to: 1) }
  end
end
