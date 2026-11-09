# Captures an authorized Razorpay payment (manual-capture merchant accounts) so it is not
# auto-refunded. Order confirmation itself happens on the payment.captured webhook.
class CapturePaymentJob < ApplicationJob
  queue_as :default
  retry_on RazorpayGateway::GatewayError, wait: :polynomially_longer, attempts: 5

  def perform(payment_id, gateway_payment_id)
    payment = Payment.find_by(id: payment_id)
    return unless payment&.pending?

    gateway = RazorpayGateway.for_store(payment.order.organization)
    return unless gateway&.configured?

    result = PaymentCaptureCheck.call(gateway: gateway, payment: payment, gateway_payment_id: gateway_payment_id)
    return if result.captured? || result.failed?

    if result.mismatch?
      Rails.logger.error("[CapturePaymentJob] Not capturing payment #{payment.id}: #{result.message}")
      return
    end

    # Still pending (gateway unreachable / not yet authorized): retry with backoff.
    raise RazorpayGateway::GatewayError, "Capture not confirmed for payment #{payment.id}: #{result.message}"
  end
end
