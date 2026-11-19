require "test_helper"

# The order lifecycle (Order's AASM state machine): which status may follow which, and the
# timeline entry every change leaves behind.
class OrderStateMachineTest < ActiveSupport::TestCase
  setup do
    @customer = users(:customer)
    @staff = users(:staff)
    @store = organizations(:default)
    @variant = product_variants(:tshirt_medium)
  end

  def order_in(status, quantity: 2)
    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: "{}")
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: @variant.price, quantity: quantity, total: @variant.price * quantity)
    order.update_columns(status: status, payment_status: status == "pending" ? "unpaid" : "paid")
    order.reload
  end

  def last_event(order) = order.order_fulfillment_events.order(:id).last

  test "the allowed transitions are read from the events, with no dead ends" do
    assert_equal %w[confirmed cancelled payment_requires_review].sort, Order::ALLOWED_TRANSITIONS["pending"].sort
    assert_equal %w[shipped cancelled payment_requires_review].sort, Order::ALLOWED_TRANSITIONS["processing"].sort
    assert_equal %w[returned delivered payment_requires_review].sort, Order::ALLOWED_TRANSITIONS["return_approved"].sort
    assert_equal %w[confirmed processing shipped delivered cancelled].sort, Order::ALLOWED_TRANSITIONS["payment_requires_review"].sort
    assert_equal Order::STATUSES.sort, Order::ALLOWED_TRANSITIONS.keys.sort
    assert_equal %w[confirmed processing], Order.statuses_allowing(:ship)
  end

  test "each fulfilment step records who did it, from what status, and why" do
    order = order_in("confirmed")
    order.start_processing!(actor: @staff, notes: "Packing")
    order.ship!(actor: @staff, metadata: { "tracking_number" => "TRK1" })
    order.deliver!(actor: @staff)

    events = order.order_fulfillment_events.order(:id).last(3)
    assert_equal %w[processing shipped delivered], events.map(&:event_type)
    assert_equal([%w[confirmed processing], %w[processing shipped], %w[shipped delivered]], events.map { |e| [e.from_status, e.to_status] })
    assert_equal [@staff] * 3, events.map(&:user)
    assert_equal "Packing", events.first.notes
    assert_equal "TRK1", events.second.metadata["tracking_number"]
    assert order.shipped_at.present?
    assert order.delivered_at.present?
  end

  test "an event that isn't allowed from the current status changes nothing" do
    order = order_in("pending")
    assert_raises(AASM::InvalidTransition) { order.ship!(actor: @staff) }
    assert_equal "pending", order.reload.status
    assert_not order.may_deliver?
  end

  test "writing a status directly is checked against the same rules" do
    order = order_in("shipped")
    assert_not order.update(status: "pending")
    assert_match "cannot transition from 'shipped' to 'pending'", order.errors[:status].join

    order = order_in("return_approved")
    assert_not order.update(status: "cancelled"), "an approved return is completed, not cancelled"
  end

  test "a rejected return goes back to delivered without moving the delivery date (the return window)" do
    order = order_in("delivered")
    order.update_columns(delivered_at: 3.days.ago)
    delivered_at = order.reload.delivered_at

    order.request_return!(actor: @customer)
    order.reject_return!(actor: @staff, notes: "Worn")

    assert_equal "delivered", order.status
    assert_equal delivered_at, order.reload.delivered_at
    assert_equal %w[return_rejected return_requested delivered], [last_event(order).event_type, last_event(order).from_status, last_event(order).to_status]
  end

  test "completing a return ends the order 'returned' only when every item came back" do
    order = order_in("return_approved", quantity: 2)
    partial = order.order_returns.create!(org_id: @store.id, user: @customer, status: "completed", reason: "Size", refund_amount: @variant.price, requested_at: Time.current)
    partial.order_return_items.create!(order_item: order.order_items.first, quantity: 1)
    order.complete_return!(actor: @staff)
    assert_equal "delivered", order.status

    order.update_columns(status: "return_approved")
    rest = order.order_returns.create!(org_id: @store.id, user: @customer, status: "completed", reason: "Size", refund_amount: @variant.price, requested_at: Time.current)
    rest.order_return_items.create!(order_item: order.order_items.first, quantity: 1)
    order.reload.complete_return!(actor: @staff)
    assert_equal "returned", order.status
    assert_equal "returned", last_event(order).event_type
  end

  test "any order can be flagged for review with the reason, and a second flag is a note, not an error" do
    %w[pending delivered returned cancelled return_rejected].each do |status|
      order = order_in(status)
      assert order.flag_payment_review!(reason: "amount_mismatch"), status
      assert_equal "payment_requires_review", order.reload.status
      assert_equal "amount_mismatch", last_event(order).metadata["review_reason"]
      assert_equal "system", last_event(order).metadata["actor_type"]
    end

    order = order_in("payment_requires_review")
    assert_equal false, order.flag_payment_review!(reason: "refund_discrepancy")
    assert_equal "note_added", last_event(order).event_type
    assert_equal "refund_discrepancy", last_event(order).notes
  end

  test "the owner resolves a review to the status the order should be in" do
    order = order_in("payment_requires_review")
    order.resolve_review!(:shipped, actor: users(:admin), notes: "Checked with Razorpay")

    assert_equal "shipped", order.status
    assert_equal ["payment_review_resolved", "payment_requires_review", "shipped"], [last_event(order).event_type, last_event(order).from_status, last_event(order).to_status]
    assert_equal %w[confirmed processing shipped delivered], Order.statuses_reached_by(:resolve_review)
  end

  test "an unpaid order that expires is cancelled with the reason, and its stock comes back" do
    order = order_in("pending")
    order.update_columns(expires_at: 1.minute.ago)
    stock = @variant.reload.stock

    order.expire!

    assert_equal "cancelled", order.reload.status
    assert_equal Order::EXPIRY_NOTE, order.cancellation_reason
    assert order.cancelled_at.present?
    assert_equal stock + 2, @variant.reload.stock
    assert_equal %w[cancelled pending cancelled], [last_event(order).event_type, last_event(order).from_status, last_event(order).to_status]
  end

  test "the team is offered only the statuses that can come next" do
    assert_equal %w[cancelled], order_in("pending").team_next_statuses
    assert_equal %w[processing shipped cancelled].sort, order_in("confirmed").team_next_statuses.sort
    assert_equal %w[delivered], order_in("shipped").team_next_statuses
    assert_empty order_in("delivered").team_next_statuses, "returns have their own workflow"
    assert_empty order_in("return_requested").team_next_statuses
    assert_equal %w[confirmed processing shipped delivered cancelled], order_in("payment_requires_review").team_next_statuses
  end

  test "an event without saving (no bang) records nothing" do
    order = order_in("confirmed")
    assert_no_difference -> { OrderFulfillmentEvent.count } do
      order.start_processing(actor: @staff)
    end
    assert_equal "confirmed", order.reload.status
  end
end

# The admin order screen: its buttons come from the lifecycle, and shipping sends tracking details.
class OrderStatusButtonsTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @staff = users(:staff)
    @variant = product_variants(:tshirt_medium)
    @order = Order.create!(organization: @store, user: users(:customer), status: "pending", payment_status: "unpaid", shipping_address: "{}")
    @order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: @variant.price, quantity: 1, total: @variant.price)
    @order.update_columns(status: "confirmed", payment_status: "paid")
  end

  test "the admin view lists the next statuses, and marking shipped takes the tracking details sent with it" do
    get api_v1_order_url(@order), headers: auth_headers_for(@staff), as: :json
    assert_equal %w[processing shipped cancelled].sort, response.parsed_body.dig("data", "next_statuses").sort

    patch api_v1_order_url(@order), headers: auth_headers_for(@staff), as: :json,
                                    params: { order: { status: "shipped", carrier_name: "Delhivery", tracking_number: "DL123", notes: "Fragile" } }
    assert_response :success
    data = response.parsed_body["data"]
    assert_equal "shipped", data["status"]
    assert_equal %w[delivered], data["next_statuses"]
    assert_equal %w[Delhivery DL123], [@order.reload.carrier_name, @order.tracking_number]
    assert_equal "Fragile", @order.order_fulfillment_events.order(:id).last.notes
  end

  test "a status the lifecycle doesn't allow is refused and nothing changes" do
    patch api_v1_order_url(@order), headers: auth_headers_for(@staff), as: :json, params: { order: { status: "delivered" } }
    assert_response :unprocessable_entity
    assert_equal "confirmed", @order.reload.status
  end
end
