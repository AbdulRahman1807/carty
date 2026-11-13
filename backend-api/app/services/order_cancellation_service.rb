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

  # Authoritatively cancels an order, releases inventory and coupon reservations,
  # and coordinates refund workflow for paid orders.
  def self.cancel!(order, actor:, reason: nil)
    authorize_actor!(order, actor)

    order.with_lock do
      # 1. Idempotency check: Already cancelled
      if order.status == "cancelled"
        return {
          success: true,
          order: order,
          already_cancelled: true,
          message: "Order is already cancelled"
        }
      end

      # 2. Strict eligibility validation
      if %w[shipped delivered return_requested return_approved return_rejected returned].include?(order.status)
        raise CancellationError.new(
          "Order cannot be cancelled after shipment (current status: '#{order.status}')",
          :unprocessable_entity
        )
      end

      unless %w[pending confirmed processing payment_requires_review].include?(order.status)
        raise CancellationError.new(
          "Order in status '#{order.status}' cannot be cancelled",
          :unprocessable_entity
        )
      end

      from_status = order.status
      # Only orders the customer was told were confirmed (an invoice is issued on payment) get a
      # cancellation email; an unpaid checkout that is abandoned or expires stays silent.
      customer_was_told_confirmed = order.invoice_number.present?

      # 3. Release inventory and reserved coupon capacity (strictly once via inventory_released lock)
      order.release_inventory!

      # 4. Update order state to cancelled
      order.update!(
        status: "cancelled",
        cancelled_at: Time.current,
        cancellation_reason: reason
      )

      # 5. Record fulfillment event
      order.record_fulfillment_event!(
        event_type: "cancelled",
        from_status: from_status,
        to_status: "cancelled",
        actor: actor,
        notes: reason,
        metadata: {
          "previous_status" => from_status,
          "cancelled_at" => order.cancelled_at.iso8601,
          "inventory_released" => true
        }
      )

      if customer_was_told_confirmed
        cancelled_by = actor.is_a?(User) && actor.id == order.user_id && !actor.admin? ? "customer" : "store"
        Notifications.deliver_later("order_cancelled", order, cancelled_by: cancelled_by)
      end

      # 6. Coordinate refund for paid orders
      refund_result = nil
      completed_payment = order.payments.where(status: %w[completed partially_refunded]).last

      if completed_payment && order.payment_status != "refunded"
        refund_amount = completed_payment.remaining_refundable_amount
        if refund_amount > 0
          refund_result = RefundService.process_refund(
            payment: completed_payment,
            amount: refund_amount,
            reason: "Cancellation refund: #{reason.presence || 'Order cancelled'}",
            actor: actor,
            idempotency_key: refund_idempotency_key(order, completed_payment)
          )
        end
      end

      {
        success: true,
        order: order,
        already_cancelled: false,
        refund_result: refund_result
      }
    end
  end

  # Idempotency key of the refund a cancellation issues for one payment (also used to find it).
  def self.refund_idempotency_key(order, payment)
    "cancel_refund_order_#{order.id}_payment_#{payment.id}"
  end

  private

  def self.authorize_actor!(order, actor)
    return if actor == :system

    unless actor.is_a?(User)
      raise CancellationError.new("Actor is not authorized to cancel this order", :forbidden)
    end

    is_store_admin = actor.admin? && actor.org_id == order.org_id
    is_order_owner = actor.id == order.user_id && actor.org_id == order.org_id

    unless is_store_admin || is_order_owner
      raise CancellationError.new("Actor is not authorized to cancel this order", :forbidden)
    end
  end
end
