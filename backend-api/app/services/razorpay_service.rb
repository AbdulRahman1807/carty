# frozen_string_literal: true

# app/services/razorpay_service.rb
# Backward-compatible facade delegating to the thread-safe RazorpayGateway.
class RazorpayService
  class PaymentError < StandardError
    attr_reader :http_code, :error_data

    def initialize(message = nil, http_code: nil, error_data: nil)
      super(message)
      @http_code = http_code
      @error_data = error_data
    end
  end

  class ClientError < PaymentError; end
  class ServerError < PaymentError; end
  class NetworkTimeoutError < PaymentError; end
  class RateLimitedError < PaymentError; end
  class GatewayTimeoutError < PaymentError; end
  class ConflictError < PaymentError; end
  class MalformedResponseError < PaymentError; end

  def self.key_id
    RazorpayGateway.for_standalone&.key_id || (Rails.env.production? ? nil : "rzp_test_placeholder_key")
  end

  def self.key_secret
    RazorpayGateway.for_standalone&.key_secret || (Rails.env.production? ? nil : "test_placeholder_secret")
  end

  def self.webhook_secret
    RazorpayGateway.for_standalone&.webhook_secret || (Rails.env.production? ? nil : "test_webhook_secret")
  end

  def self.configured?
    if Rails.env.production?
      key_id.present? && key_secret.present? && key_id.to_s.exclude?("placeholder")
    else
      key_id.present? && key_secret.present?
    end
  end

  def self.test_mode?
    key_id.to_s.start_with?("rzp_test_")
  end

  # Creates a Razorpay Order using standalone platform credentials
  def self.create_order(amount_paise:, currency: "INR", receipt:)
    unless configured?
      raise PaymentError, "Payment gateway is not configured"
    end
    raise PaymentError, "Amount must be a positive integer in paise" if amount_paise.to_i < 100

    gateway = RazorpayGateway.for_standalone
    raise PaymentError, "Payment gateway is not configured" unless gateway

    gateway.create_order(amount_paise: amount_paise, currency: currency, receipt: receipt)
  end

  # Verifies the payment signature using standalone platform credentials
  def self.verify_payment_signature(razorpay_order_id:, razorpay_payment_id:, razorpay_signature:)
    gateway = RazorpayGateway.for_standalone
    return false unless gateway

    gateway.verify_payment_signature(
      razorpay_order_id: razorpay_order_id,
      razorpay_payment_id: razorpay_payment_id,
      razorpay_signature: razorpay_signature
    )
  end

  # Verifies the webhook signature using standalone platform credentials
  def self.verify_webhook_signature(raw_body:, signature:)
    gateway = RazorpayGateway.for_standalone
    return false unless gateway

    gateway.verify_webhook_signature(raw_body: raw_body, signature: signature)
  end

  # Issues a refund using standalone platform credentials
  def self.refund_payment(payment_id:, amount_paise: nil, notes: {}, idempotency_key: nil)
    gateway = RazorpayGateway.for_standalone
    raise PaymentError, "Payment gateway is not configured" unless gateway

    gateway.refund_payment(
      payment_id: payment_id,
      amount_paise: amount_paise,
      notes: notes,
      idempotency_key: idempotency_key
    )
  rescue RazorpayGateway::RateLimitedError => e
    raise RateLimitedError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::GatewayTimeoutError => e
    raise GatewayTimeoutError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ConflictError => e
    raise ConflictError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::MalformedResponseError => e
    raise MalformedResponseError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ClientError => e
    raise ClientError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ServerError => e
    raise ServerError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::NetworkTimeoutError => e
    raise NetworkTimeoutError.new(e.message)
  rescue RazorpayGateway::GatewayError => e
    raise PaymentError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  end

  # Fetches a single refund using standalone platform credentials
  def self.fetch_refund(refund_id)
    gateway = RazorpayGateway.for_standalone
    raise PaymentError, "Payment gateway is not configured" unless gateway

    gateway.fetch_refund(refund_id)
  rescue RazorpayGateway::RateLimitedError => e
    raise RateLimitedError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::GatewayTimeoutError => e
    raise GatewayTimeoutError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ConflictError => e
    raise ConflictError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::MalformedResponseError => e
    raise MalformedResponseError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ClientError => e
    raise ClientError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::ServerError => e
    raise ServerError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  rescue RazorpayGateway::NetworkTimeoutError => e
    raise NetworkTimeoutError.new(e.message)
  rescue RazorpayGateway::GatewayError => e
    raise PaymentError.new(e.message, http_code: e.http_code, error_data: e.error_data)
  end

  # Fetches all refunds for a payment across pagination pages
  def self.fetch_all_payment_refunds(payment_id:, anchor_to: nil, max_pages: 5, limit: 100)
    gateway = RazorpayGateway.for_standalone
    raise PaymentError, "Payment gateway is not configured" unless gateway

    gateway.fetch_all_payment_refunds(
      payment_id: payment_id,
      anchor_to: anchor_to,
      max_pages: max_pages,
      limit: limit
    )
  end
end
