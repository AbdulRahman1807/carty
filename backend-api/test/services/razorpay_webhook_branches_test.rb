# frozen_string_literal: true

require "test_helper"

# F48: a capture webhook that doesn't match the payment we hold never confirms the order: a
# different payment id, or a payment Razorpay reports as not captured, flags it for review. And a
# correct capture for an order already under review completes the payment but leaves the order
# for the owner to decide.
class RazorpayWebhookBranchesTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @order = Order.create!(user: users(:customer), organization: organizations(:default), shipping_address: { email: "riya@example.com" }.to_json)
    @order.update_columns(status: "pending", payment_status: "unpaid", total: 500)
    @payment = @order.payments.create!(provider: "razorpay", payment_reference: "order_br_#{SecureRandom.hex(3)}", amount: 500, currency: "INR", status: "pending")
  end

  def capture(payment_id:, status: "captured")
    body = { "event" => "payment.captured", "event_id" => "evt_#{SecureRandom.hex(6)}",
             "payload" => { "payment" => { "entity" => { "id" => payment_id, "order_id" => @payment.payment_reference,
                                                         "amount" => 50_000, "currency" => "INR", "status" => status, } } }, }
    RazorpayWebhookProcessor.call(RazorpayWebhookEvent.parse(body.to_json))
  end

  test "a capture for a different payment than the one recorded flags the order instead of confirming it" do
    @payment.update_columns(gateway_payment_id: "pay_seen_at_checkout")

    capture(payment_id: "pay_someone_else")

    assert_equal "payment_requires_review", @order.reload.status
    assert_not_equal "completed", @payment.reload.status
    assert_match(/Gateway payment id mismatch/, @order.order_fulfillment_events.last.notes)
  end

  test "a capture event whose payment Razorpay reports as only authorized flags the order" do
    capture(payment_id: "pay_br_1", status: "authorized")

    assert_equal "payment_requires_review", @order.reload.status
    assert_not_equal "completed", @payment.reload.status
    assert_match(/Unexpected payment status 'authorized'/, @order.order_fulfillment_events.last.notes)
  end

  test "a correct capture for an order already under review completes the payment and leaves the order for the owner" do
    @order.flag_payment_review!(reason: "payment_mismatch")

    capture(payment_id: "pay_br_2")

    assert_equal "completed", @payment.reload.status
    assert_equal "order_under_review", @payment.gateway_response["review_reason"]
    assert_equal "payment_requires_review", @order.reload.status
  end

  test "a second capture on an order already paid is recorded as a duplicate payment, once" do
    capture(payment_id: "pay_br_first")
    assert_equal "completed", @payment.reload.status

    assert_difference -> { @order.payments.count }, 1 do
      capture(payment_id: "pay_br_second")
      capture(payment_id: "pay_br_second")
    end

    duplicate = @order.payments.find_by!(gateway_payment_id: "pay_br_second")
    assert_equal @payment.id, duplicate.duplicate_of_payment_id
    assert_equal "completed", duplicate.status
    assert duplicate.requires_manual_review
    assert_equal "confirmed", @order.reload.status, "the order keeps being fulfilled"
  end
end
