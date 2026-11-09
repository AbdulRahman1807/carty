# frozen_string_literal: true

# In-memory stand-in for the Razorpay API, used by every test by default (see test_helper:
# RazorpayGateway.from_env returns one of these). It exists only in the test suite: the
# production RazorpayGateway has no test-environment branches or canned responses.
#
# Signatures are real HMACs over the fake keys below, so signature checks behave exactly as
# in production. API calls are answered from an in-memory registry:
#   - create_order records the order (amount, currency);
#   - a payment's order is learned from a successful checkout signature check, from a local
#     Payment carrying that gateway_payment_id, or registered explicitly with
#     FakeRazorpayGateway.register_payment(...);
#   - fetch_payment returns that payment as "captured", with the order's amount and currency,
#     so PaymentCaptureCheck's strict id/order/amount/currency checks apply in tests too.
# Tests that need real HTTP behaviour construct RazorpayGateway.new(...) and stub HTTParty.
class FakeRazorpayGateway < RazorpayGateway
  KEY_ID = "rzp_test_suite_key"
  KEY_SECRET = "test_suite_key_secret"
  WEBHOOK_SECRET = "test_suite_webhook_secret"

  class << self
    def registry
      @registry ||= { orders: {}, payments: {}, links: {} }
    end

    def reset!
      @registry = nil
    end

    # Registers a gateway payment explicitly (status "authorized", "failed", odd amounts, ...).
    def register_payment(id:, order_id:, amount:, currency: "INR", status: "captured", **extra)
      registry[:payments][id.to_s] = {
        "id" => id.to_s, "entity" => "payment", "order_id" => order_id.to_s,
        "amount" => amount.to_i, "currency" => currency, "status" => status,
      }.merge(extra.deep_stringify_keys)
    end
  end

  def initialize(key_id: KEY_ID, key_secret: KEY_SECRET, webhook_secret: WEBHOOK_SECRET)
    super
  end

  def create_order(amount_paise:, currency: "INR", receipt:)
    raise GatewayError, "Amount must be a positive integer in paise" if amount_paise.to_i < 100

    id = "order_test_#{SecureRandom.hex(8)}"
    data = { "id" => id, "entity" => "order", "amount" => amount_paise, "currency" => currency, "receipt" => receipt, "status" => "created" }
    self.class.registry[:orders][id] = data
    entity(data)
  end

  def verify_payment_signature(razorpay_order_id:, razorpay_payment_id:, razorpay_signature:)
    super.tap do |valid|
      self.class.registry[:links][razorpay_payment_id.to_s] = razorpay_order_id.to_s if valid
    end
  end

  def fetch_payment(payment_id)
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    entity(payment_data(payment_id))
  end

  def capture_payment(payment_id:, amount_paise:, currency: "INR")
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    data = payment_data(payment_id).merge("status" => "captured", "amount" => amount_paise, "currency" => currency)
    self.class.registry[:payments][payment_id.to_s] = data
    entity(data)
  end

  def refund_payment(payment_id:, amount_paise: nil, notes: {}, **)
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    entity({ "id" => "rfnd_test_#{SecureRandom.hex(8)}", "entity" => "refund", "payment_id" => payment_id,
             "amount" => amount_paise, "status" => "processed", "notes" => notes, })
  end

  def fetch_refund(refund_id)
    raise GatewayError, "Refund ID is required" if refund_id.blank?

    entity({ "id" => refund_id, "entity" => "refund", "payment_id" => "pay_test_#{SecureRandom.hex(8)}",
             "amount" => 1000, "currency" => "INR", "status" => "processed", "created_at" => Time.current.to_i, })
  end

  def fetch_payment_refunds_page(payment_id:, **)
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    []
  end

  private

  def payment_data(payment_id)
    id = payment_id.to_s
    registered = self.class.registry[:payments][id]
    return registered if registered

    order_id = self.class.registry[:links][id] || Payment.find_by(gateway_payment_id: id)&.payment_reference
    return { "id" => id, "entity" => "payment", "status" => "captured" } if order_id.blank?

    order = self.class.registry[:orders][order_id]
    local = Payment.find_by(payment_reference: order_id)
    amount = order ? order["amount"] : local && (local.amount.to_d * 100).round.to_i
    currency = order ? order["currency"] : local&.currency || "INR"
    { "id" => id, "entity" => "payment", "order_id" => order_id, "amount" => amount, "currency" => currency, "status" => "captured" }
  end

  # Same shape as RazorpayGateway#handle_http_response results.
  def entity(data)
    OpenStruct.new(data.merge(to_h: data))
  end
end
