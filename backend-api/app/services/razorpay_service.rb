# app/services/razorpay_service.rb
require "openssl"

class RazorpayService
  class PaymentError < StandardError; end

  def self.key_id
    ENV["RAZORPAY_KEY_ID"].presence || (Rails.env.production? ? nil : "rzp_test_placeholder_key")
  end

  def self.key_secret
    ENV["RAZORPAY_KEY_SECRET"].presence || (Rails.env.production? ? nil : "test_placeholder_secret")
  end

  def self.webhook_secret
    ENV["RAZORPAY_WEBHOOK_SECRET"].presence || (Rails.env.production? ? nil : "test_webhook_secret")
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

  # Creates a Razorpay Order
  # amount must be in paise (e.g. ₹100.00 -> 10000 paise)
  def self.create_order(amount_paise:, currency: "INR", receipt:)
    unless configured?
      raise PaymentError, "Payment gateway is not configured"
    end

    raise PaymentError, "Amount must be a positive integer in paise" if amount_paise.to_i < 100

    # If running in test environment or with placeholder mock keys, return a mock Razorpay Order
    if Rails.env.test? || key_id == "rzp_test_placeholder_key"
      mock_id = "order_test_#{SecureRandom.hex(8)}"
      return OpenStruct.new(
        id: mock_id,
        amount: amount_paise,
        currency: currency,
        receipt: receipt,
        status: "created",
        to_h: {
          "id" => mock_id,
          "amount" => amount_paise,
          "currency" => currency,
          "receipt" => receipt,
          "status" => "created"
        }
      )
    end

    Razorpay.setup(key_id, key_secret)
    Razorpay::Order.create(
      amount: amount_paise,
      currency: currency,
      receipt: receipt
    )
  rescue PaymentError
    raise
  rescue StandardError => e
    # Sanitize error message to prevent leaking any sensitive credential patterns
    safe_message = e.message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED_KEY]").gsub(/key_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
    Rails.logger.error("[RazorpayService] Failed to create gateway order: #{safe_message}")
    raise PaymentError, "Payment gateway unavailable: #{safe_message}"
  end

  # Verifies the payment signature sent back from the Razorpay checkout frontend modal
  def self.verify_payment_signature(razorpay_order_id:, razorpay_payment_id:, razorpay_signature:)
    return false if razorpay_order_id.blank? || razorpay_payment_id.blank? || razorpay_signature.blank?
    return false unless key_secret.present?

    expected_signature = OpenSSL::HMAC.hexdigest(
      "SHA256",
      key_secret,
      "#{razorpay_order_id}|#{razorpay_payment_id}"
    )

    Rack::Utils.secure_compare(expected_signature, razorpay_signature)
  end

  # Verifies the webhook signature using the RAW request body
  def self.verify_webhook_signature(raw_body:, signature:)
    return false if raw_body.blank? || signature.blank?
    return false unless webhook_secret.present?

    expected_signature = OpenSSL::HMAC.hexdigest(
      "SHA256",
      webhook_secret,
      raw_body
    )

    Rack::Utils.secure_compare(expected_signature, signature)
  end

  # Issues a refund via Razorpay
  def self.refund_payment(payment_id:, amount_paise: nil, notes: {})
    raise PaymentError, "Payment ID is required" if payment_id.blank?

    if Rails.env.test? || key_id == "rzp_test_placeholder_key"
      mock_refund_id = "rfnd_test_#{SecureRandom.hex(8)}"
      return OpenStruct.new(
        id: mock_refund_id,
        payment_id: payment_id,
        amount: amount_paise,
        status: "processed",
        to_h: {
          "id" => mock_refund_id,
          "payment_id" => payment_id,
          "amount" => amount_paise,
          "status" => "processed"
        }
      )
    end

    Razorpay.setup(key_id, key_secret)
    params = {}
    params[:amount] = amount_paise if amount_paise.present?
    params[:notes] = notes if notes.present?

    Razorpay::Payment.fetch(payment_id).refund(params)
  rescue StandardError => e
    safe_message = e.message.to_s.gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
    Rails.logger.error("[RazorpayService] Failed to process refund: #{safe_message}")
    raise PaymentError, "Refund failed: #{safe_message}"
  end
end
