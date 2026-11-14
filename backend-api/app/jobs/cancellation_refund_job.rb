# frozen_string_literal: true

# Refunds a cancelled order (OrderCancellationService.issue_refund!). Queued inside the
# cancellation's transaction, so it exists if and only if the cancellation committed; the
# Razorpay call runs here, with no order row lock held.
class CancellationRefundJob < ApplicationJob
  queue_as :default

  def perform(order_id, actor_id = nil)
    OrderCancellationService.issue_refund!(Order.find_by(id: order_id), actor: User.find_by(id: actor_id))
  end
end
