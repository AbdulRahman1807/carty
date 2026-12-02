require "test_helper"

# Every status column with a lifecycle is an AASM state machine (StatusLifecycle): status moves
# through events, and a direct write is held to the same rules.
class StatusLifecyclesTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
    @order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: "{}")
  end

  def payment(status: "pending", amount: 100)
    @order.payments.create!(provider: "razorpay", payment_reference: "order_#{SecureRandom.hex(6)}", amount: amount, currency: "INR", status: status)
  end

  def refund_op(status: "requested")
    payment(status: "completed").refund_operations.create!(amount: 10, currency: "INR", status: status, idempotency_key: "idem_#{SecureRandom.hex(6)}")
  end

  # ---- Payments ----

  test "a payment completes from pending, or after a failed attempt, and a late failure never undoes it" do
    p = payment
    p.mark_failed!("card declined")
    assert_equal "failed", p.status
    p.mark_completed!("gateway_payment_id" => "pay_1")
    assert_equal %w[completed pay_1], [p.reload.status, p.gateway_payment_id]

    assert_equal false, p.mark_failed!("late webhook")
    assert_equal "completed", p.reload.status
  end

  test "refunds move a payment to partially refunded, then refunded; nothing goes back to pending" do
    p = payment(status: "completed")
    p.record_refund!(:partially_refunded)
    p.record_refund!(:refunded)
    assert_equal "refunded", p.status

    assert_not p.update(status: "pending")
    assert_match "cannot transition from 'refunded' to 'pending'", p.errors[:status].join
    assert_raises(AASM::InvalidTransition) { payment.record_refund!(:refunded) }
  end

  # ---- The order's payment status ----

  test "an order is paid once, then refunded in part or in full" do
    @order.receive_payment!
    @order.record_refund!(:partially_refunded)
    @order.record_refund!(:refunded)
    assert_equal "refunded", @order.reload.payment_status

    order = Order.create!(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", shipping_address: "{}")
    assert_not order.update(payment_status: "refunded"), "an unpaid order can't be refunded"
    assert_raises(AASM::InvalidTransition) { order.reload.record_refund!(:refunded) }
  end

  # ---- Refund operations ----

  test "a processed refund is final; before that the status follows what Razorpay reports" do
    op = refund_op(status: "submitted")
    op.mark_failed!("gateway said failed")
    assert_equal "failed", op.status
    op.mark_processed!("rfnd_1")
    assert_equal %w[processed rfnd_1], [op.reload.status, op.gateway_refund_id]

    assert_equal false, op.mark_failed!("late")
    assert_equal false, op.mark_reconciliation_needed!("late")
    assert_raises(AASM::InvalidTransition) { op.settle! }
    assert_not op.update(status: "submitted")
    assert_equal "processed", op.reload.status
  end

  test "a rate-limited refund is resubmitted; a failed one is not" do
    op = refund_op(status: "submitted")
    op.mark_rate_limited!("rzp_test_key throttled")
    assert_equal ["rate_limited", "[FILTERED] throttled"], [op.status, op.last_error]
    assert op.mark_submitted!

    failed = refund_op(status: "failed")
    assert_equal false, failed.mark_submitted!
    assert_equal "failed", failed.reload.status
  end

  # ---- Returns ----

  test "a return is approved or rejected, and only an approved return is completed" do
    ret = @order.order_returns.create!(org_id: @store.id, user: @customer, reason: "Size", refund_amount: 0, requested_at: Time.current)
    assert ret.eligible_for_decision?
    assert_not ret.eligible_for_receipt?
    assert_raises(AASM::InvalidTransition) { ret.complete! }

    ret.approve!
    ret.complete!
    assert_equal "completed", ret.reload.status
    assert_not ret.update(status: "requested")
    assert_equal %w[requested approved rejected completed], OrderReturn::STATUSES
  end

  # ---- Coupon reservations ----

  test "a coupon reservation is confirmed or released once, and a released one stays released" do
    coupon = Coupon.create!(org_id: @store.id, code: "LIFE10", discount_type: "percentage", discount_value: 10)
    redemption = CouponRedemption.create!(coupon: coupon, order: @order, user: @customer, discount_amount: 5)

    assert redemption.confirm!
    assert redemption.confirm!, "repeating is harmless"
    assert_equal 1, coupon.reload.redemptions_count
    assert redemption.release!
    assert_equal 0, coupon.reload.redemptions_count
    assert_equal false, redemption.confirm!
    assert_not redemption.update(status: "reserved")
  end

  # ---- Email deliveries ----

  test "an email is claimed for sending, then delivered; a stalled send goes back to pending" do
    delivery = NotificationDelivery.claim(notification_type: "order_confirmation", record: @order, recipient: "a@example.com")
    assert_equal ["sending", 1], [delivery.status, delivery.attempts_count]

    delivery.requeue!
    assert_equal "pending", delivery.status
    delivery = NotificationDelivery.claim(notification_type: "order_confirmation", record: @order, recipient: "a@example.com")
    delivery.mark_delivered!
    assert_equal "delivered", delivery.reload.status

    assert_nil NotificationDelivery.claim(notification_type: "order_confirmation", record: @order, recipient: "a@example.com")
    assert_not delivery.update(status: "sending"), "a delivered email is never sent again"
  end

  # ---- The store ----

  test "a store is published and unpublished, both safely repeatable, and has no other status" do
    store = organizations(:default)
    store.unpublish!
    store.unpublish!
    assert store.draft?
    store.publish!
    assert store.published?
    assert_equal %w[draft published], Organization::STATUSES
    assert_not store.update(status: "archived")
  end

  # ---- Reviews ----

  test "reviews are moderated, re-moderated, and sent back for moderation when edited" do
    review = Review.create!(product: @variant.product, user: @customer, rating: 5, body: "Great")
    assert review.pending?

    assert review.moderate!("approved", users(:staff), "Fine")
    assert_equal ["approved", users(:staff)], [review.reload.status, review.moderated_by]
    assert_equal false, review.moderate!("rejected", users(:staff)), "a rejection needs a reason"
    assert review.moderate!("rejected", users(:staff), reason: "abusive")
    assert_equal false, review.moderate!("deleted", users(:staff))

    review.resubmit!
    assert review.reload.pending?
  end
end
