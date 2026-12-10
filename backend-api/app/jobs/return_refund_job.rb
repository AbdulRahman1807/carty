# frozen_string_literal: true

# Refunds a received return (OrderReturnService.issue_refund!). Queued inside the receipt's
# transaction, so it exists if and only if the receipt committed; the Razorpay call runs here,
# with no order row lock held. For a cash-on-delivery order it records the refund the team paid
# (refund_method and reference, as entered when receiving the return). See AutomaticRefund for
# what happens when the refund doesn't go through.
class ReturnRefundJob < ApplicationJob
  include AutomaticRefund

  queue_as :default

  def perform(order_return_id, actor_id = nil, refund_method = nil, reference = nil)
    order_return = OrderReturn.find_by(id: order_return_id)
    result = OrderReturnService.issue_refund!(
      order_return, actor: User.find_by(id: actor_id), refund_method: refund_method, reference: reference
    )
    return unless result

    payment = OrderReturnService.refundable_payment(order_return.order)
    handle_refund_outcome(result, payment: payment, idempotency_key: OrderReturnService.refund_idempotency_key(order_return, payment)) if payment
  end
end
