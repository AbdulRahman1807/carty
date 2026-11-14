# frozen_string_literal: true

# Refunds a received return (OrderReturnService.issue_refund!). Queued inside the receipt's
# transaction, so it exists if and only if the receipt committed; the Razorpay call runs here,
# with no order row lock held.
class ReturnRefundJob < ApplicationJob
  queue_as :default

  def perform(order_return_id, actor_id = nil)
    OrderReturnService.issue_refund!(OrderReturn.find_by(id: order_return_id), actor: User.find_by(id: actor_id))
  end
end
