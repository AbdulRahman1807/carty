require "test_helper"

class CustomerNotificationJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    @user = users(:customer)
    @org = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)

    @order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: {
        name: "Test Customer",
        email: "customer.notify@example.com"
      }.to_json
    )

    @payment = Payment.create!(
      order: @order,
      amount: 499.00,
      currency: "INR",
      status: "completed",
      payment_reference: "order_rzp_job_1",
      gateway_payment_id: "pay_rzp_job_1"
    )
  end

  test "delivers order_confirmation email and creates NotificationDelivery record" do
    assert_emails 1 do
      CustomerNotificationJob.perform_now("order_confirmation", "Order", @order.id)
    end

    delivery = NotificationDelivery.find_by(
      notification_type: "order_confirmation",
      record: @order
    )
    assert_not_nil delivery
    assert_equal "delivered", delivery.status
    assert_equal "customer.notify@example.com", delivery.recipient
  end

  test "idempotent delivery: running job twice sends email exactly once" do
    # Run 1: Sends email
    assert_emails 1 do
      CustomerNotificationJob.perform_now("order_confirmation", "Order", @order.id)
    end
    assert_equal 1, NotificationDelivery.where(notification_type: "order_confirmation", record: @order).count

    # Run 2: Duplicate invocation must be safely skipped!
    assert_no_emails do
      CustomerNotificationJob.perform_now("order_confirmation", "Order", @order.id)
    end
    # Still exactly 1 delivery record in database
    assert_equal 1, NotificationDelivery.where(notification_type: "order_confirmation", record: @order).count
  end

  test "delivers payment_failed email idempotently" do
    @payment.update_columns(status: "failed", gateway_response: { "description" => "Payment expired" }) # a declined attempt

    assert_emails 1 do
      CustomerNotificationJob.perform_now("payment_failed", "Payment", @payment.id)
    end

    delivery = NotificationDelivery.find_by(notification_type: "payment_failed", record: @payment)
    assert_not_nil delivery
    assert_equal "delivered", delivery.status

    # Retry duplicate should not send email
    assert_no_emails do
      CustomerNotificationJob.perform_now("payment_failed", "Payment", @payment.id)
    end
  end

  test "delivers payment_requires_review email idempotently" do
    @order.update!(status: "payment_requires_review")

    assert_emails 1 do
      CustomerNotificationJob.perform_now("payment_requires_review", "Order", @order.id, { "payment_id" => @payment.id })
    end

    delivery = NotificationDelivery.find_by(notification_type: "payment_requires_review", record: @order)
    assert_not_nil delivery
    assert_equal "delivered", delivery.status

    # Duplicate invocation
    assert_no_emails do
      CustomerNotificationJob.perform_now("payment_requires_review", "Order", @order.id, { "payment_id" => @payment.id })
    end
  end

  test "delivers refund_processed email idempotently" do
    refund_op = @payment.refund_operations.create!(
      amount: 499.00,
      currency: "INR",
      status: "processed",
      idempotency_key: "rfnd_job_test_1",
      gateway_refund_id: "rfnd_rzp_job_1"
    )

    assert_emails 1 do
      CustomerNotificationJob.perform_now("refund_processed", "RefundOperation", refund_op.id)
    end

    delivery = NotificationDelivery.find_by(notification_type: "refund_processed", record: refund_op)
    assert_not_nil delivery
    assert_equal "delivered", delivery.status

    # Duplicate invocation
    assert_no_emails do
      CustomerNotificationJob.perform_now("refund_processed", "RefundOperation", refund_op.id)
    end
  end
end
