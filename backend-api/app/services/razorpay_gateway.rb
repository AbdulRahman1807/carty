# frozen_string_literal: true

# app/services/razorpay_gateway.rb
# Thread-safe, stateless Razorpay gateway client that avoids request-time global mutation.
require "openssl"
require "httparty"

class RazorpayGateway
  class GatewayError < StandardError
    attr_reader :http_code, :error_data

    def initialize(message = nil, http_code: nil, error_data: nil)
      super(message)
      @http_code = http_code
      @error_data = error_data
    end
  end

  class ConfigurationError < GatewayError; end

  # Definitive client rejections (400, 401, 403, 404, 422) where non-execution is established
  class ClientError < GatewayError; end

  # Gateway internal errors (5xx)
  class ServerError < GatewayError; end

  # Network transport interruptions (timeouts, resets, dropped sockets)
  class NetworkTimeoutError < GatewayError; end

  # Transient rate limiting (429 Too Many Requests) - intent remains valid, safe to retry with same key
  class RateLimitedError < GatewayError; end

  # Upstream gateway timeouts (408 Request Timeout) - status uncertain, requires reconciliation
  class GatewayTimeoutError < GatewayError; end

  # Upstream conflict / concurrent gateway collision (409 Conflict) - requires reconciliation
  class ConflictError < GatewayError; end

  # Malformed or incomplete response (2xx with unparseable body or missing entity ID)
  class MalformedResponseError < GatewayError; end

  PaginationResult = Struct.new(
    :items,
    :complete,
    :item_count,
    :page_count,
    :safety_cap_reached,
    :failure_reason,
    keyword_init: true
  ) do
    def complete?
      !!complete
    end

    def safety_cap_reached?
      !!safety_cap_reached
    end
  end

  API_BASE = "https://api.razorpay.com/v1"

  ENV_KEYS = %w[RAZORPAY_KEY_ID RAZORPAY_KEY_SECRET RAZORPAY_WEBHOOK_SECRET].freeze

  attr_reader :key_id, :key_secret, :webhook_secret

  def initialize(key_id:, key_secret:, webhook_secret:)
    @key_id = key_id
    @key_secret = key_secret
    @webhook_secret = webhook_secret
  end

  # Razorpay credentials are DEPLOYMENT configuration: they come only from the environment
  # (RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET, RAZORPAY_WEBHOOK_SECRET) and are never stored in
  # or editable through the app. Each client deployment is one store with the client's own
  # Razorpay account. Returns nil when the keys are not set: there are no placeholder keys
  # and no canned responses, so an unconfigured store fails loudly instead of faking success.
  def self.from_env
    key_id = ENV["RAZORPAY_KEY_ID"].to_s.strip.presence
    key_secret = ENV["RAZORPAY_KEY_SECRET"].to_s.strip.presence
    return nil if key_id.nil? || key_secret.nil?

    new(key_id: key_id, key_secret: key_secret, webhook_secret: ENV["RAZORPAY_WEBHOOK_SECRET"].to_s.strip.presence)
  end

  # Kept for call sites that pass the store; every store in a deployment shares the
  # deployment's credentials.
  def self.for_store(_store = nil)
    from_env
  end

  def configured?
    key_id.present? && key_secret.present?
  end

  def webhook_configured?
    webhook_secret.present?
  end

  # "live" for rzp_live_ keys, otherwise "test". Derived from the key itself, never from
  # the Rails environment, so a staging server with live keys still reports "live".
  def mode
    key_id.to_s.start_with?("rzp_live_") ? "live" : "test"
  end

  def test_mode?
    mode == "test"
  end

  # Browser tests point this at a local stand-in (RAZORPAY_API_BASE). Production always talks to Razorpay.
  def api_base
    return API_BASE if Rails.env.production?

    ENV["RAZORPAY_API_BASE"].presence || API_BASE
  end

  # Last 4 characters of the key ID, for display. Never expose the secret or webhook secret.
  def key_id_hint
    key_id.to_s[-4..]
  end

  # Creates a Razorpay gateway order
  # amount_paise must be positive integer in paise (₹1.00 = 100 paise)
  def create_order(amount_paise:, currency: "INR", receipt:)
    raise GatewayError, "Amount must be a positive integer in paise" if amount_paise.to_i < 100


    response = HTTParty.post(
      "#{api_base}/orders",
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
  # rubocop:todo Metrics/MethodLength
  def refund_payment(payment_id:, amount_paise: nil, notes: {}, idempotency_key: nil)
    raise GatewayError, "Payment ID is required" if payment_id.blank?


    body_params = {}
    body_params[:amount] = amount_paise if amount_paise.present?
    body_params[:notes] = notes if notes.present?

    headers = { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" }
    headers["X-Refund-Idempotency"] = idempotency_key.to_s if idempotency_key.present?

    response = HTTParty.post(
      "#{api_base}/payments/#{payment_id}/refund",
      basic_auth: { username: key_id, password: key_secret },
      headers: headers,
      body: body_params.to_json,
      timeout: 15
    )

    handle_http_response(response, "process refund")
  rescue GatewayError
    raise
  rescue Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Refund network timeout: #{safe_error}")
    raise NetworkTimeoutError.new("Payment gateway network timeout: #{safe_error}")
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Refund failed: #{safe_error}")
    raise GatewayError, "Refund failed: #{safe_error}"
  end
  # rubocop:enable Metrics/MethodLength

  # Fetches a single refund by ID
  def fetch_refund(refund_id)
    raise GatewayError, "Refund ID is required" if refund_id.blank?


    response = HTTParty.get(
      "#{api_base}/refunds/#{refund_id}",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      timeout: 15
    )

    handle_http_response(response, "fetch refund")
  rescue GatewayError
    raise
  rescue Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Fetch refund network timeout: #{safe_error}")
    raise NetworkTimeoutError.new("Payment gateway network timeout: #{safe_error}")
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Fetch refund failed: #{safe_error}")
    raise GatewayError, "Fetch refund failed: #{safe_error}"
  end

  # Fetches a payment entity (status is one of created/authorized/captured/refunded/failed).
  def fetch_payment(payment_id)
    raise GatewayError, "Payment ID is required" if payment_id.blank?


    response = HTTParty.get(
      "#{api_base}/payments/#{payment_id}",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      timeout: 15
    )

    handle_http_response(response, "fetch payment")
  rescue GatewayError
    raise
  rescue Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError => e
    raise NetworkTimeoutError.new("Payment gateway network timeout: #{sanitize_error(e.message)}")
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Fetch payment failed: #{safe_error}")
    raise GatewayError, "Fetch payment failed: #{safe_error}"
  end

  # Captures an authorized payment (needed when the merchant account uses manual capture).
  def capture_payment(payment_id:, amount_paise:, currency: "INR")
    raise GatewayError, "Payment ID is required" if payment_id.blank?


    response = HTTParty.post(
      "#{api_base}/payments/#{payment_id}/capture",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      body: { amount: amount_paise, currency: currency }.to_json,
      timeout: 15
    )

    handle_http_response(response, "capture payment")
  rescue GatewayError
    raise
  rescue Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError => e
    raise NetworkTimeoutError.new("Payment gateway network timeout: #{sanitize_error(e.message)}")
  rescue StandardError => e
    safe_error = sanitize_error(e.message)
    Rails.logger.error("[RazorpayGateway] Capture payment failed: #{safe_error}")
    raise GatewayError, "Capture payment failed: #{safe_error}"
  end

  # Fetches multiple refunds for a payment across pagination pages
  # rubocop:todo Metrics/MethodLength
  def fetch_all_payment_refunds(payment_id:, anchor_to: nil, max_pages: 5, limit: 100)
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    seen_ids = Set.new
    deduped_items = []
    skip = 0
    anchor_timestamp = anchor_to || Time.current.to_i
    actual_pages = 0

    max_pages.times do |page_index|
      actual_pages = page_index + 1
      items = fetch_payment_refunds_page(payment_id: payment_id, count: limit, skip: skip, to: anchor_timestamp)

      items.each do |item_h|
        item_id = item_h["id"]
        if item_id.present? && seen_ids.add?(item_id)
          deduped_items << item_h
        end
      end

      if items.size < limit
        return PaginationResult.new(
          items: deduped_items,
          complete: true,
          item_count: deduped_items.size,
          page_count: actual_pages,
          safety_cap_reached: false,
          failure_reason: nil
        )
      end

      skip += limit
    end

    PaginationResult.new(
      items: deduped_items,
      complete: false,
      item_count: deduped_items.size,
      page_count: max_pages,
      safety_cap_reached: true,
      failure_reason: :max_page_cap_reached
    )
  rescue HTTParty::Error, Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
    PaginationResult.new(
      items: deduped_items,
      complete: false,
      item_count: deduped_items.size,
      page_count: actual_pages,
      safety_cap_reached: false,
      failure_reason: e.message
    )
  end
  # rubocop:enable Metrics/MethodLength

  # One page of a payment's refunds (newest first, created at or before `to`), as an array
  # of string-keyed hashes. Raises GatewayError on an HTTP error, or the underlying network
  # error (Timeout::Error, SocketError, ...) on a transport failure.
  def fetch_payment_refunds_page(payment_id:, count:, skip:, to:)
    raise GatewayError, "Payment ID is required" if payment_id.blank?

    response = HTTParty.get(
      "#{api_base}/payments/#{payment_id}/refunds?count=#{count}&skip=#{skip}&to=#{to}",
      basic_auth: { username: key_id, password: key_secret },
      headers: { "Content-Type" => "application/json", "User-Agent" => "Carty-Gateway/1.0" },
      timeout: 15
    )
    result = handle_http_response(response, "list payment refunds")
    Array(result["items"]).map { |item| item.respond_to?(:to_h) ? item.to_h.stringify_keys : item }
  end

  private

  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def handle_http_response(response, action_desc)
    raw_body = response.body.to_s
    body = JSON.parse(raw_body) rescue nil

    if response.code.between?(200, 299)
      valid_entity = body.is_a?(Hash) && (body["id"].present? || body["entity"] == "collection" || body["items"].is_a?(Array))
      unless valid_entity
        safe_body = sanitize_error(raw_body[0..120])
        raise MalformedResponseError.new(
          "Gateway 2xx response for #{action_desc} was malformed or missing entity ID (raw: #{safe_body})",
          http_code: response.code,
          error_data: body
        )
      end

      OpenStruct.new(body.merge(to_h: body))
    elsif response.code == 429
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Too many requests to payment gateway") : "Rate limit exceeded (code: 429)"
      safe_msg = sanitize_error(err_msg)
      raise RateLimitedError.new("Failed to #{action_desc}: #{safe_msg}", http_code: 429, error_data: body)
    elsif response.code == 408
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Gateway request timeout") : "Gateway request timeout (code: 408)"
      safe_msg = sanitize_error(err_msg)
      raise GatewayTimeoutError.new("Failed to #{action_desc}: #{safe_msg}", http_code: 408, error_data: body)
    elsif response.code == 409
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Gateway conflict") : "Gateway conflict (code: 409)"
      safe_msg = sanitize_error(err_msg)
      raise ConflictError.new("Failed to #{action_desc}: #{safe_msg}", http_code: 409, error_data: body)
    elsif response.code.between?(400, 499)
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Gateway client error (code: #{response.code})") : "Gateway error (code: #{response.code})"
      safe_msg = sanitize_error(err_msg)
      raise ClientError.new("Failed to #{action_desc}: #{safe_msg}", http_code: response.code, error_data: body)
    elsif response.code >= 500
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Gateway server error (code: #{response.code})") : "Gateway server error (code: #{response.code})"
      safe_msg = sanitize_error(err_msg)
      raise ServerError.new("Failed to #{action_desc}: #{safe_msg}", http_code: response.code, error_data: body)
    else
      err_msg = body.is_a?(Hash) ? (body.dig("error", "description") || "Gateway error (code: #{response.code})") : "Gateway error (code: #{response.code})"
      safe_msg = sanitize_error(err_msg)
      raise GatewayError.new("Failed to #{action_desc}: #{safe_msg}", http_code: response.code, error_data: body)
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  def sanitize_error(msg)
    msg.to_s
       .gsub(/rzp_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
       .gsub(/key_[a-zA-Z0-9_]+/, "[FILTERED_KEY]")
       .gsub(/secret_[a-zA-Z0-9_]+/, "[FILTERED_SECRET]")
  end
end
