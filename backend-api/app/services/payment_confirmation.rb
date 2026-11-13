# frozen_string_literal: true

# Single place where a CAPTURED gateway payment is applied to its order. Used by both the
# client-side verify endpoint and the payment.captured / order.paid webhook, which can race:
# callers must hold the order row lock, then the payment row lock (always in that order), so
# whichever arrives second sees payment.completed? and becomes a no-op.
#
# Outcomes:
#   :already_completed - this payment was applied before (idempotent replay / lost race)
#   :confirmed         - order confirmed and paid
#   :duplicate         - a DIFFERENT payment already paid this order (e.g. the customer paid
#                        twice). The order is untouched and keeps being fulfilled; the extra
#                        payment is linked via duplicate_of_payment_id, flagged for manual
#                        review, and refunded (automatically if the store enables
#                        business_settings["auto_refund_duplicate_payments"], otherwise by an
#                        admin from GET /api/v1/admin/payment_reviews).
#   :requires_review   - money received but the order must not be auto-confirmed:
#                        * late_payment_after_release: order expired/cancelled, stock released
#                        * order_under_review: order was already flagged (e.g. amount mismatch)
class PaymentConfirmation
  PAID_PAYMENT_STATUSES = %w[completed partially_refunded refunded].freeze

  # gateway_payment_id is required: webhook payloads carry it inside payload.payment.entity,
  # not at the top level, and refunds are issued against it.
  def self.apply!(order:, payment:, gateway_payment_id:, gateway_data: {}, source: nil)
    return :already_completed if payment.completed?

    raise ArgumentError, "gateway_payment_id is required" if gateway_payment_id.blank?

    gateway_data = gateway_data.to_h.merge("gateway_payment_id" => gateway_payment_id)

    if (original = original_payment_for(order, payment))
      return apply_duplicate!(order, payment, original, gateway_data)
    end

    from_status = order.status
    reason = review_reason(order)
    if reason
      order.update!(status: "payment_requires_review") unless order.payment_requires_review?
      order.update!(payment_status: "paid") unless order.payment_status == "paid"
      payment.mark_completed!(gateway_data.merge("review_reason" => reason))
      record_event!(order, from_status, payment, source, reason)
      remove_purchased_from_cart(order)
      Notifications.deliver_later("payment_requires_review", order, payment_id: payment.id, reason: reason)
      Notifications.deliver_later("staff_payment_review", order, reason: reason)
      return :requires_review
    end

    order.update!(status: "confirmed", payment_status: "paid")
    order.confirm_coupon_redemption!
    payment.mark_completed!(gateway_data)
    record_event!(order, from_status, payment, source, nil)
    remove_purchased_from_cart(order)
    Notifications.deliver_later("order_confirmation", order)
    Notifications.deliver_later("staff_new_order", order)
    :confirmed
  end

  # The cart is kept until the order is paid (an abandoned or failed payment must not cost
  # the customer their cart); now it drops what this order bought. Runs once per order,
  # because a replayed confirmation returns :already_completed before reaching here. A cart
  # problem never blocks the payment: it runs in a savepoint and is only logged.
  def self.remove_purchased_from_cart(order)
    cart = order.user&.cart
    return unless cart

    Cart.transaction(requires_new: true) { cart.remove_purchased!(order) }
  rescue StandardError => e
    Rails.logger.error("[PaymentConfirmation] Could not update cart for order #{order.id}: #{e.message}")
  end

  # Order timeline entry for the payment-driven status change.
  def self.record_event!(order, from_status, payment, source, reason)
    order.record_fulfillment_event!(
      event_type: "status_change",
      from_status: from_status,
      to_status: order.status,
      actor: :system,
      notes: reason ? "Payment received; order flagged for review (#{reason})" : "Payment captured",
      metadata: { "payment_id" => payment.id, "gateway_payment_id" => payment.gateway_payment_id, "source" => source, "review_reason" => reason }.compact
    )
  end

  # The earliest non-duplicate payment that already settled this order, if any.
  def self.original_payment_for(order, payment)
    order.payments.where(status: PAID_PAYMENT_STATUSES, duplicate_of_payment_id: nil)
         .where.not(id: payment.id).order(:created_at).first
  end

  def self.apply_duplicate!(order, payment, original, gateway_data)
    payment.mark_completed!(gateway_data.merge("review_reason" => "duplicate_payment"))
    payment.update!(duplicate_of_payment_id: original.id, requires_manual_review: true)

    order.record_fulfillment_event!(
      event_type: "note_added",
      to_status: order.status,
      actor: :system,
      notes: "Duplicate payment received; it must be refunded to the customer",
      metadata: { "duplicate_payment_id" => payment.id, "original_payment_id" => original.id, "amount" => payment.amount.to_s }
    )

    if auto_refund_duplicates?(order.organization)
      payment_id = payment.id
      ActiveRecord.after_all_transactions_commit { RefundDuplicatePaymentJob.perform_later(payment_id) }
    end
    Notifications.deliver_later("staff_duplicate_payment", payment)
    :duplicate
  end

  def self.auto_refund_duplicates?(organization)
    settings = organization&.business_settings.is_a?(Hash) ? organization.business_settings : {}
    ActiveModel::Type::Boolean.new.cast(settings["auto_refund_duplicate_payments"]) == true
  end

  def self.review_reason(order)
    if order.inventory_released? || order.cancelled?
      "late_payment_after_release"
    elsif order.payment_requires_review?
      "order_under_review"
    end
  end
end
