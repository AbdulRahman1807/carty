# frozen_string_literal: true

# Refunds a cancelled order (OrderCancellationService.issue_refund!). Queued inside the
# cancellation's transaction, so it exists if and only if the cancellation committed; the
# Razorpay call runs here, with no order row lock held. See AutomaticRefund for what happens
# when the refund doesn't go through.
class CancellationRefundJob < ApplicationJob
  include AutomaticRefund

  queue_as :default

  def perform(order_id, actor_id = nil)
    order = Order.find_by(id: order_id)
    result = OrderCancellationService.issue_refund!(order, actor: User.find_by(id: actor_id))
    return unless result

    payment = OrderCancellationService.refundable_payment(order)
    handle_refund_outcome(result, payment: payment, idempotency_key: OrderCancellationService.refund_idempotency_key(order, payment)) if payment
  end
end
