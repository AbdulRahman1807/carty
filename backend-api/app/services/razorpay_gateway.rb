# frozen_string_literal: true

# app/services/razorpay_gateway.rb
# Thread-safe, stateless Razorpay gateway client that avoids request-time global mutation.
require "openssl"
require "httparty"

class RazorpayGateway
  class GatewayError < StandardError; end
  class ConfigurationError < StandardError; end

  attr_reader :key_id, :key_secret, :webhook_secret, :environment

  def initialize(key_id:, key_secret:, webhook_secret:, environment: "production")
    @key_id = key_id
    @key_secret = key_secret
    @webhook_secret = webhook_secret
    @environment = environment
  end

  def self.operating_mode
    "standalone"
  end

  def self.validate_operating_mode!
    true
  end

  def self.standalone_mode?
    true
  end

  def self.multi_tenant_mode?
    false
  end

  # Resolves the gateway for the store:
  # Checks database-backed store payment config first, falling back to environment credentials.
  def self.for_store(store = nil)
    target_store = store || (defined?(Organization) ? Organization.current_store : nil)
    config = target_store&.active_payment_config ||
             target_store&.merchant_payment_configs&.find_by(provider: "razorpay", is_active: true)

    if config.present?
      new(
        key_id: config.key_id,
        key_secret: config.key_secret,
        webhook_secret: config.webhook_secret,
        environment: config.environment
      )
    else
      for_standalone
    end
  end

  class << self
    alias_method :for_organization, :for_store
  end

  # Standalone gateway instance backed by platform environment variables
  def self.for_standalone
    key_id = ENV["RAZORPAY_KEY_ID"].presence || (Rails.env.production? ? nil : "rzp_test_placeholder_key")
    key_secret = ENV["RAZORPAY_KEY_SECRET"].presence || (Rails.env.production? ? nil : "test_placeholder_secret")
    webhook_secret = ENV["RAZORPAY_WEBHOOK_SECRET"].presence || (Rails.env.production? ? nil : "test_webhook_secret")

    return nil if key_id.blank? || key_secret.blank?

    new(
      key_id: key_id,
      key_secret: key_secret,
      webhook_secret: webhook_secret,
      environment: Rails.env.production? ? "production" : "test"
    )
  end

  def configured?
    if Rails.env.production?
      key_id.present? && key_secret.present? && !key_id.to_s.include?("placeholder")
    else
      key_id.present? && key_secret.present?
    end
  end

  def test_mode?
    key_id.to_s.start_with?("rzp_test_") || environment != "production"
  end

  # Creates a Razorpay gateway order
  # amount_paise must be positive integer in paise (₹1.00 = 100 paise)
  def create_order(amount_paise:, currency: "INR", receipt:)
    raise GatewayError, "Amount must be a positive integer in paise" if amount_paise.to_i < 100

    # In test environment or placeholder mode, return a deterministic mock entity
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

    response = HTTParty.post(
      "https://api.razorpay.com/v1/orders",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      body: { amount: amount_paise, currency: currency, receipt: receipt }.to_json,
      timeout: 15
    )

    handle_http_response(response, "create gateway order")
  rescue GatewayError
    raise
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Order creation failed: #{safe_error}")
    raise GatewayError, "Payment gateway unavailable: #{safe_error}"
  end

  # Verifies the HMAC-SHA256 signature returned from client-side checkout
  def verify_payment_signature(razorpay_order_id:, razorpay_payment_id:, razorpay_signature:)
    return false if razorpay_order_id.blank? || razorpay_payment_id.blank? || razorpay_signature.blank?
    return false if key_secret.blank?

    expected = OpenSSL::HMAC.hexdigest("SHA256", key_secret, "#{razorpay_order_id}|#{razorpay_payment_id}")
    Rack::Utils.secure_compare(expected, razorpay_signature)
  end

  # Verifies the HMAC-SHA256 webhook signature against the raw request body
  def verify_webhook_signature(raw_body:, signature:)
    return false if raw_body.blank? || signature.blank?
    return false if webhook_secret.blank?

    expected = OpenSSL::HMAC.hexdigest("SHA256", webhook_secret, raw_body)
    Rack::Utils.secure_compare(expected, signature)
  end

  # Issues a refund via Razorpay API
  def refund_payment(payment_id:, amount_paise: nil, notes: {})
    raise GatewayError, "Payment ID is required" if payment_id.blank?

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

    body_params = {}
    body_params[:amount] = amount_paise if amount_paise.present?
    body_params[:notes] = notes if notes.present?

    response = HTTParty.post(
      "https://api.razorpay.com/v1/payments/#{payment_id}/refund",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      body: body_params.to_json,
      timeout: 15
    )

    handle_http_response(response, "process refund")
  rescue GatewayError
    raise
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Refund failed: #{safe_error}")
    raise GatewayError, "Refund failed: #{safe_error}"
  end

  private

  def handle_http_response(response, action_desc)
    body = JSON.parse(response.body) rescue {}
    if response.code.between?(200, 299)
      OpenStruct.new(body.merge(to_h: body))
    else
      err_msg = body.dig("error", "description") || "Gateway error (code: #{response.code})"
      safe_msg = sanitize_error(err_msg)
      raise GatewayError, "Failed to #{action_desc}: #{safe_msg}"
    end
  end

  def sanitize_error(msg)
    msg.to_s
       .gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
       .gsub(/key_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
       .gsub(/secret_[a-zA-Z0-9_]+/, "[FILTERED_SECRET]")
  end
end
