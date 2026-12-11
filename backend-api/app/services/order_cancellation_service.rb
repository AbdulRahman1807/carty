# app/services/order_cancellation_service.rb
# frozen_string_literal: true

class OrderCancellationService
  class CancellationError < StandardError
    attr_reader :status_code

    def initialize(message, status_code = :unprocessable_entity)
      super(message)
      @status_code = status_code
    end
  end

  # Authoritatively cancels an order and releases inventory and coupon reservations. For a paid
  # order it queues CancellationRefundJob in the same transaction: the cancellation and the
  # refund intent commit together (Solid Queue uses the primary database), and the Razorpay call
  # happens in the job, never while this order's row lock is held.
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.cancel!(order, actor:, reason: nil)
    authorize_actor!(order, actor)

    order.with_lock do
      # 1. Idempotency check: Already cancelled
      if order.status == "cancelled"
        return {
          success: true,
          order: order,
          already_cancelled: true,
          message: "Order is already cancelled",
        }
      end

      # 2. Strict eligibility validation
      if %w[shipped delivered return_requested return_approved return_rejected returned].include?(order.status)
        raise CancellationError.new(
          "Order cannot be cancelled after shipment (current status: '#{order.status}')",
          :unprocessable_entity
        )
      end

      # A payment review can be raised on any order (a refund discrepancy on a delivered one).
      # Goods that left the warehouse are never cancelled or put back in stock; the owner
      # resolves the review instead. Only the store team cancels an order under review.
      if order.payment_requires_review?
        if order.shipped_at.present?
          raise CancellationError.new(
            "This order had already shipped when it was flagged for review, so it can't be cancelled. Resolve the review instead.",
            :unprocessable_entity
          )
        end
        unless actor == :system || (actor.store_team? && actor.org_id == order.org_id)
          raise CancellationError.new(
            "The store is checking this order's payment. Contact the store to cancel it.",
            :unprocessable_entity
          )
        end
      end

      unless order.may_cancel?
        raise CancellationError.new(
          "Order in status '#{order.status}' cannot be cancelled",
          :unprocessable_entity
        )
      end

      from_status = order.status
      # Only orders the customer was told were confirmed (paid online, or placed as cash on
      # delivery) get a cancellation email; an unpaid checkout that is abandoned or expires stays
      # silent.
      customer_was_told_confirmed = from_status != "pending"

      # 3. Release inventory and reserved coupon capacity (strictly once via inventory_released lock)
      order.release_inventory!

      # 4. Cancel (the event sets cancelled_at and records the timeline entry)
      order.cancellation_reason = reason
      order.cancel!(actor: actor, notes: reason, metadata: { "previous_status" => from_status, "inventory_released" => true })

      # 6. Queue the refund for a paid order (see method comment)
      refund_amount = refundable_payment(order)&.remaining_refundable_amount || BigDecimal("0")
      if refund_amount.positive?
        CancellationRefundJob.perform_later(order.id, actor.is_a?(User) ? actor.id : nil)
      end

      if actor.is_a?(User) && actor.store_team? && actor.org_id == order.org_id
        ActivityEvent.record!(
          action: "order.cancelled",
          actor: actor,
          subject: order,
          store: order.organization,
          changes: { "status" => { "from" => from_status, "to" => "cancelled" } },
          metadata: { reason: reason.presence, refund_amount: ActivityEvent.money(refund_amount) }.compact
        )
      end

      if customer_was_told_confirmed
        cancelled_by = actor.is_a?(User) && actor.id == order.user_id && !actor.store_team? ? "customer" : "store"
        Notifications.deliver_later("order_cancelled", order, cancelled_by: cancelled_by, refund_amount: refund_amount.to_s("F"))
      end

      {
        success: true,
        order: order,
        already_cancelled: false,
        refund_amount: refund_amount,
      }
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Refunds what's left on a cancelled order's payment. Runs in CancellationRefundJob, outside
  # any order lock (RefundService takes its own short locks around the Razorpay call). Safe to
  # run more than once: it does nothing once this cancellation's refund has been started.
  def self.issue_refund!(order, actor: nil)
    return nil unless order&.cancelled?

    payment = refundable_payment(order)
    return nil unless payment

    key = refund_idempotency_key(order, payment)
    return nil if payment.refund_operations.exists?(idempotency_key: key)

    amount = payment.remaining_refundable_amount
    return nil unless amount.positive?

    RefundService.process_refund(
      payment: payment,
      amount: amount,
      reason: "Cancellation refund: #{order.cancellation_reason.presence || 'Order cancelled'}",
      actor: actor,
      idempotency_key: key
    )
  end

  # The order's own payment. A duplicate payment is never part of the order and is refunded
  # through its own flow (RefundDuplicatePaymentJob / payment reviews).
  def self.refundable_payment(order)
    order.payments.where(duplicate_of_payment_id: nil, status: %w[completed partially_refunded])
         .order(:created_at).last
  end

  # Idempotency key of the refund a cancellation issues for one payment (also used to find it).
  def self.refund_idempotency_key(order, payment)
    "cancel_refund_order_#{order.id}_payment_#{payment.id}"
  end

  private_class_method def self.authorize_actor!(order, actor)
    return if actor == :system

    unless actor.is_a?(User)
      raise CancellationError.new("Actor is not authorized to cancel this order", :forbidden)
    end

    is_store_team = actor.store_team? && actor.org_id == order.org_id
    is_order_owner = actor.id == order.user_id && actor.org_id == order.org_id

    unless is_store_team || is_order_owner
      raise CancellationError.new("Actor is not authorized to cancel this order", :forbidden)
    end
  end
end
