# frozen_string_literal: true

# Emails to the store's own staff (Organization#order_notification_recipients), sent through
# Notifications ("staff_*" types). Replies go to the customer where there is one, so staff can
# answer straight from their inbox.
class StoreMailer < ApplicationMailer
  REVIEW_REASONS = {
    "late_payment_after_release" => "The payment arrived after the order had expired and its stock was released. " \
                                    "Check stock, then confirm the order or cancel it (which refunds the customer).",
    "order_under_review" => "The order was already flagged for review when the payment arrived.",
    "payment_mismatch" => "The payment's amount, currency or order didn't match what Razorpay reported, " \
                          "so the order was not confirmed automatically.",
    "refund_discrepancy" => "The refunds recorded at Razorpay don't match this order's refund records.",
    "reconciliation_anomaly" => "Razorpay reported a refund for this order that is already recorded against another payment. " \
                                "Check it under Needs attention in the admin panel, then mark it resolved.",
  }.freeze

  # A paid, confirmed order to pack.
  def new_order(order, to:)
    prepare(order)
    mail(to: to, reply_to: order.customer_email.presence,
         subject: "[#{@store_name}] New order #{order.order_number}: #{inr(order.total)}")
  end

  # Money was received but the order needs a person to decide (see REVIEW_REASONS).
  def payment_review(order, reason:, to:)
    prepare(order)
    @reason = REVIEW_REASONS.fetch(reason.to_s, "This order's payment needs checking before it can be fulfilled.")
    mail(to: to, subject: "[#{@store_name}] Payment needs review: order #{order.order_number}")
  end

  # A second payment for an order that was already paid; it must be refunded.
  def duplicate_payment(payment, to:)
    @payment = payment
    prepare(payment.order)
    @auto_refund = PaymentConfirmation.auto_refund_duplicates?(@order.organization)
    mail(to: to, subject: "[#{@store_name}] Duplicate payment on order #{@order.order_number}")
  end

  # A refund that needs a person: Razorpay turned it down, or it has been unresolved for 10
  # minutes (RefundReconciliationService, AutomaticRefund).
  def refund_attention(refund_op, to:)
    @refund_op = refund_op
    prepare(refund_op.payment.order)
    @failed = refund_op.failed?
    mail(to: to, subject: "[#{@store_name}] Refund #{@failed ? 'failed' : 'needs checking'}: order #{@order.order_number}")
  end

  def return_requested(order_return, to:)
    @order_return = order_return
    prepare(order_return.order)
    @return_lines = order_return.order_return_items.includes(order_item: :product_variant).map do |ret_item|
      { label: item_label(ret_item.order_item), quantity: ret_item.quantity }
    end
    mail(to: to, reply_to: @order.customer_email.presence,
         subject: "[#{@store_name}] Return requested: order #{@order.order_number}")
  end

  private

  def prepare(order)
    @order = order
    store = order.organization || Organization.current_store
    @store_name = store&.name.presence || "Store"
    @customer_name = order.customer_name
    @customer_email = order.customer_email
    @order_lines = order.order_items.includes(:product_variant).map do |item|
      { label: item_label(item), quantity: item.quantity, total: item.price.to_d * item.quantity }
    end
    @admin_url = admin_orders_url
  end
end
