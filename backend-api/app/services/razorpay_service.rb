# frozen_string_literal: true

# app/services/razorpay_service.rb
# Backward-compatible facade delegating to the thread-safe RazorpayGateway.
class RazorpayService
  class PaymentError < StandardError; end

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
      key_id.present? && key_secret.present? && !key_id.to_s.include?("placeholder")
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
  def self.refund_payment(payment_id:, amount_paise: nil, notes: {})
    gateway = RazorpayGateway.for_standalone
    raise PaymentError, "Payment gateway is not configured" unless gateway

    gateway.refund_payment(payment_id: payment_id, amount_paise: amount_paise, notes: notes)
  end
end
