# frozen_string_literal: true

# Starts online payment for an order: a Razorpay order the checkout window pays against, and
# the pending Payment that records it. Idempotent: an order that already has a pending payment
# is given that one again, so a double click or a retry never opens a second gateway order.
# The amount is always the order's total on the server, never one the client sends.
#
# The order is locked while its state is checked and the payment is created.
class GatewayOrderCreation
  def self.call(order:, gateway:)
    new(order, gateway).call
  end

  def initialize(order, gateway)
    @order = order
    @gateway = gateway
  end

  def call
    @order.with_lock { start_payment }
  rescue ActiveRecord::RecordNotUnique
    # Another request created the pending payment first.
    reuse_pending_payment || refuse("payments.concurrency_conflict", "Concurrent payment attempt conflict. Please retry.", :conflict)
  rescue RazorpayGateway::GatewayError => e
    refuse("payments.gateway_error", e.message, :service_unavailable)
  end

  private

  def start_payment
    refusal = ineligibility
    return refusal if refusal

    if @order.payment_awaiting_capture?
      return refuse("payments.awaiting_capture",
                    "A payment for this order is still being confirmed with the bank. Please wait for it before paying again.",
                    :conflict)
    end

    if @order.expired?
      @order.expire!
      return refuse("payments.order_expired", "Order has expired and inventory has been released")
    end
    return refuse("payments.invalid_amount", "Order total must be greater than zero") unless @order.total.to_d.positive?

    reuse_pending_payment || create_payment
  end

  def ineligibility
    return refuse("payments.already_paid", "Order has already been paid") if @order.payment_status == "paid"
    return refuse("payments.order_cancelled", "Order has been cancelled") if @order.status == "cancelled"
    return refuse("payments.order_not_payable", "This order is paid in cash on delivery") if @order.cash_on_delivery?

    return if @order.status == "pending" && @order.payment_status == "unpaid"

    refuse("payments.order_not_payable",
           "Order is not eligible for payment in its current status (#{@order.status}/#{@order.payment_status})")
  end

  def reuse_pending_payment
    existing = @order.payments.find_by(status: "pending")
    return if existing&.payment_reference.blank?

    PaymentResult.success(
      checkout_data(existing.payment_reference, Inr.to_paise(@order.total), existing.currency || "INR", reused: true),
      key: "payments.order_reused"
    )
  end

  def create_payment
    amount_paise = Inr.to_paise(@order.total)
    gateway_order = @gateway.create_order(amount_paise: amount_paise, currency: "INR", receipt: @order.order_number)

    payment = @order.payments.create!(
      provider: "razorpay",
      payment_reference: gateway_order.id,
      amount: @order.total,
      currency: "INR",
      status: "pending",
      gateway_response: gateway_order.to_h
    )

    PaymentResult.success(
      checkout_data(payment.payment_reference, amount_paise, payment.currency, reused: false),
      key: "payments.order_created",
      status: :created
    )
  end

  # What the checkout window needs to open.
  def checkout_data(razorpay_order_id, amount_paise, currency, reused:)
    {
      razorpay_order_id: razorpay_order_id,
      amount: amount_paise,
      currency: currency,
      key_id: @gateway.key_id,
      order_id: @order.id,
      order_number: @order.order_number,
      is_reused: reused,
    }
  end

  def refuse(key, message, status = :unprocessable_entity)
    PaymentResult.failure(key, message, status)
  end
end
