# frozen_string_literal: true

# Confirms with Razorpay that a payment has actually been CAPTURED before an order is
# confirmed. A valid checkout signature only proves the payment was authorized; on
# merchant accounts configured for manual capture, authorized payments are auto-refunded
# by Razorpay unless captured. This check fetches the payment and, if it is merely
# authorized, captures it for the expected amount.
#
# Performs HTTP calls, so it must run OUTSIDE database row locks.
class PaymentCaptureCheck
  Result = Struct.new(:outcome, :gateway_data, :message, keyword_init: true) do
    def captured? = outcome == :captured
    def pending? = outcome == :pending
    def failed? = outcome == :failed
    def mismatch? = outcome == :mismatch
  end

  def self.call(gateway:, payment:, gateway_payment_id:)
    new(gateway, payment, gateway_payment_id).call
  end

  def initialize(gateway, payment, gateway_payment_id)
    @gateway = gateway
    @payment = payment
    @gateway_payment_id = gateway_payment_id
  end

  def call
    entity = @gateway.fetch_payment(@gateway_payment_id)
    data = entity.to_h.stringify_keys

    if (mismatch = detect_mismatch(data))
      return Result.new(outcome: :mismatch, gateway_data: data, message: mismatch)
    end

    case data["status"]
    when "captured"
      Result.new(outcome: :captured, gateway_data: data)
    when "authorized"
      capture!(data)
    when "failed"
      Result.new(outcome: :failed, gateway_data: data, message: data["error_description"].presence || "Payment failed at gateway")
    else
      # "created" or any unexpected state: not settled yet; the webhook will finalize it.
      Result.new(outcome: :pending, gateway_data: data, message: "Payment status is '#{data['status']}'")
    end
  rescue RazorpayGateway::GatewayError => e
    # Could not confirm right now. Never confirm the order on uncertainty; the
    # payment.captured webhook (or a client retry) will finalize it.
    Rails.logger.warn("[PaymentCaptureCheck] Unable to confirm capture for #{@gateway_payment_id}: #{e.message}")
    Result.new(outcome: :pending, gateway_data: {}, message: e.message)
  end

  private

  def expected_paise
    (@payment.amount.to_d * 100).round.to_i
  end

  # Strict: id, order_id, amount and currency must all be present and match. The canned
  # responses of a mock-mode gateway (test env / placeholder key) carry only id + status.
  def detect_mismatch(data)
    strict = !@gateway.mock_mode?

    if (strict || data.key?("id")) && data["id"].to_s != @gateway_payment_id.to_s
      return "Gateway returned payment #{data['id'].inspect}, expected #{@gateway_payment_id}"
    end
    if (strict || data.key?("order_id")) && data["order_id"].to_s != @payment.payment_reference.to_s
      return "Gateway payment belongs to a different order (#{data['order_id'].inspect})"
    end
    if (strict || data.key?("amount")) && (data["amount"].nil? || data["amount"].to_i != expected_paise)
      return "Amount mismatch: expected #{expected_paise}, got #{data['amount'].inspect}"
    end
    if (strict || data.key?("currency")) && data["currency"].to_s.upcase != @payment.currency.to_s.upcase
      return "Currency mismatch: expected #{@payment.currency}, got #{data['currency'].inspect}"
    end
    nil
  end

  # Razorpay allows exactly one capture per payment, so a duplicate capture (concurrent
  # verify + CapturePaymentJob, or a retry) is rejected by the gateway, never applied twice.
  # Any capture error — including a timeout AFTER the capture succeeded — is resolved by
  # re-fetching the payment, which is the source of truth.
  def capture!(data)
    captured = @gateway.capture_payment(
      payment_id: @gateway_payment_id,
      amount_paise: expected_paise,
      currency: @payment.currency.presence || "INR"
    )
    captured_data = data.merge(captured.to_h.stringify_keys)
    if (mismatch = detect_mismatch(captured_data))
      return Result.new(outcome: :mismatch, gateway_data: captured_data, message: mismatch)
    end
    return Result.new(outcome: :captured, gateway_data: captured_data) if captured_data["status"] == "captured"

    refetch_after_capture("Capture returned status '#{captured_data['status']}'")
  rescue RazorpayGateway::GatewayError => e
    refetch_after_capture(e.message)
  end

  def refetch_after_capture(reason)
    data = @gateway.fetch_payment(@gateway_payment_id).to_h.stringify_keys
    if (mismatch = detect_mismatch(data))
      return Result.new(outcome: :mismatch, gateway_data: data, message: mismatch)
    end
    return Result.new(outcome: :captured, gateway_data: data) if data["status"] == "captured"

    Result.new(outcome: :pending, gateway_data: data, message: reason)
  rescue RazorpayGateway::GatewayError => e
    Result.new(outcome: :pending, gateway_data: {}, message: "#{reason}; re-fetch failed: #{e.message}")
  end
end
