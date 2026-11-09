# Refunds a duplicate payment in full (only when the store enabled
# business_settings["auto_refund_duplicate_payments"]). The deterministic idempotency key
# makes retries and repeated enqueues safe: RefundService reuses the same refund intent.
class RefundDuplicatePaymentJob < ApplicationJob
  queue_as :default

  def perform(payment_id)
    payment = Payment.find_by(id: payment_id)
    return unless payment&.duplicate? && payment.remaining_refundable_amount.positive?

    result = RefundService.process_refund(
      payment: payment,
      amount: payment.remaining_refundable_amount,
      reason: "Automatic refund of duplicate payment",
      actor: nil,
      idempotency_key: "duplicate-payment-#{payment.id}"
    )

    Rails.logger.warn("[RefundDuplicatePaymentJob] payment #{payment.id}: #{result[:error]}") unless result[:success]
  end
end
