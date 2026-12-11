# frozen_string_literal: true

# Verifies a payment the customer has just made in the checkout window, and confirms the order
# if it really was paid. The checkout signature only proves the customer was authorized to pay:
# the payment is then confirmed with Razorpay (PaymentCaptureCheck) before the order is
# confirmed. The payment.captured webhook arrives separately and may race this; both apply the
# payment through PaymentConfirmation, so whichever comes second finds it done.
#
# Lock order, always: the Order, then the Payment. Gateway calls happen outside any lock.
#
# A bad signature is only refused. It is client input, so it never changes the payment's state
# (anyone holding the order could otherwise mark a genuine pending payment failed).
class CheckoutVerification
  # claimed: what the client says it paid, to compare with the payment on record:
  #   { order_id:, order_number:, amount: (paise), currency: }, any of them optional.
  def self.call(payment:, gateway:, razorpay_order_id:, razorpay_payment_id:, razorpay_signature:, claimed: {})
    new(payment, gateway, razorpay_order_id, razorpay_payment_id, razorpay_signature, claimed).call
  end

  def initialize(payment, gateway, razorpay_order_id, razorpay_payment_id, razorpay_signature, claimed)
    @payment = payment
    @order = payment.order
    @gateway = gateway
    @razorpay_order_id = razorpay_order_id
    @razorpay_payment_id = razorpay_payment_id
    @razorpay_signature = razorpay_signature
    @claimed = claimed
  end

  def call
    refusal = check_claimed_order || check_signature || check_claimed_amount_and_currency
    return refusal if refusal

    gateway_data = {}
    unless @payment.completed?
      capture = PaymentCaptureCheck.call(gateway: @gateway, payment: @payment, gateway_payment_id: @razorpay_payment_id)
      return flag_for_review(capture) if capture.mismatch?
      return fail_payment(capture) if capture.failed?
      return still_processing if capture.pending?

      gateway_data = capture.gateway_data
    end

    confirm(gateway_data)
  end

  private

  def check_claimed_order
    wrong_order = (@claimed[:order_id].present? && @payment.order_id.to_s != @claimed[:order_id].to_s) ||
                  (@claimed[:order_number].present? && @order.order_number != @claimed[:order_number])
    refuse("payments.mismatched_order", "Payment does not belong to the specified order") if wrong_order
  end

  def check_signature
    return if @gateway.verify_payment_signature(
      razorpay_order_id: @razorpay_order_id,
      razorpay_payment_id: @razorpay_payment_id,
      razorpay_signature: @razorpay_signature
    )

    Rails.logger.warn("[CheckoutVerification] Invalid checkout signature for payment #{@payment.id}")
    refuse("payments.invalid_signature", "Payment signature verification failed")
  end

  # Exact integer paise, never floats.
  def check_claimed_amount_and_currency
    if @claimed[:amount].present? && @claimed[:amount].to_i != Inr.to_paise(@payment.amount)
      return refuse("payments.amount_mismatch", "Payment amount mismatch")
    end

    return unless @claimed[:currency].present? && @claimed[:currency].to_s.upcase != @payment.currency.to_s.upcase

    refuse("payments.currency_mismatch", "Payment currency mismatch")
  end

  # Razorpay's own record of the payment disagrees with ours (amount, currency, order). The order
  # goes to the store team for review rather than being confirmed.
  def flag_for_review(capture)
    flagged = false
    @order.with_lock do
      @payment.with_lock do
        # A concurrent webhook may have applied a valid capture meanwhile; never override it.
        next if @payment.completed?

        @order.flag_payment_review!(reason: capture.message, metadata: { "payment_id" => @payment.id, "source" => "verify" })
        @payment.update!(
          gateway_payment_id: @razorpay_payment_id,
          gateway_response: @payment.gateway_response.to_h.merge("mismatch" => capture.message, "gateway_payment" => capture.gateway_data)
        )
        flagged = true
      end
    end

    if flagged
      Notifications.deliver_later("payment_requires_review", @order, payment_id: @payment.id)
      Notifications.deliver_later("staff_payment_review", @order, reason: "payment_mismatch")
    end
    PaymentResult.success(outcome_data(requires_review: true, processing: false), key: "payments.requires_review")
  end

  def fail_payment(capture)
    @payment.with_lock { @payment.mark_failed!(capture.message, capture.gateway_data) }
    refuse("payments.failed", "Payment was not completed: #{capture.message}")
  end

  # Not captured yet, or the gateway can't be reached. The order is not confirmed; the
  # payment.captured webhook is authoritative and confirms it once the payment settles. Until
  # then the payment is marked as awaiting capture, so the customer isn't asked to pay again.
  def still_processing
    @payment.with_lock do
      @payment.update!(awaiting_capture_since: Time.current) if @payment.pending? && @payment.awaiting_capture_since.nil?
    end
    PaymentResult.success(outcome_data(requires_review: false, processing: true), key: "payments.processing", status: :accepted)
  end

  def confirm(gateway_data)
    @order.with_lock do
      @payment.with_lock do
        next already_confirmed if @payment.completed?

        outcome = PaymentConfirmation.apply!(
          order: @order,
          payment: @payment,
          gateway_payment_id: @razorpay_payment_id,
          gateway_data: { "razorpay_order_id" => @razorpay_order_id, "gateway_payment" => gateway_data },
          source: "verify"
        )

        PaymentResult.success(
          {
            order_id: @order.id,
            order_number: @order.order_number,
            status: @order.status,
            payment_status: @order.payment_status,
            requires_review: outcome == :requires_review || @order.payment_requires_review?,
            duplicate_payment: outcome == :duplicate,
          },
          key: outcome == :requires_review ? "payments.requires_review" : "payments.verified",
          message: (outcome == :duplicate ? "This order was already paid. Your additional payment will be refunded." : nil)
        )
      end
    end
  end

  def already_confirmed
    PaymentResult.success(
      {
        order_id: @order.id,
        order_number: @order.order_number,
        status: @order.status,
        payment_status: @order.payment_status,
        requires_review: @order.status == "payment_requires_review",
      },
      key: "payments.verified"
    )
  end

  def outcome_data(requires_review:, processing:)
    {
      order_id: @order.id,
      order_number: @order.order_number,
      status: @order.status,
      payment_status: @order.payment_status,
      requires_review: requires_review,
      processing: processing,
    }
  end

  def refuse(key, message)
    PaymentResult.failure(key, message, :unprocessable_entity)
  end
end
