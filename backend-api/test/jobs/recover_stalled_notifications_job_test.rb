require "test_helper"

class RecoverStalledNotificationsJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    @user = users(:customer)
    @org = organizations(:default)

    @order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: { name: "Test User", email: "test.stalled@example.com" }.to_json
    )

    @payment = Payment.create!(
      order: @order,
      amount: 499.00,
      currency: "INR",
      status: "completed",
      payment_reference: "order_rzp_recov_1"
    )
  end

  test "recovers a delivery stalled in sending due to worker crash" do
    # Simulate a worker crash: record marked 'sending' 10 minutes ago
    delivery = NotificationDelivery.create!(
      notification_type: "order_confirmation",
      record: @order,
      recipient: "test.stalled@example.com",
      status: "sending",
      attempts_count: 1,
      last_attempted_at: 10.minutes.ago
    )

    assert_enqueued_with(job: CustomerNotificationJob, args: ["order_confirmation", "Order", @order.id]) do
      result = RecoverStalledNotificationsJob.perform_now
      assert_equal 1, result[:recovered_stalled]
    end

    assert_equal "pending", delivery.reload.status
  end

  test "retries a failed delivery that has attempts remaining" do
    delivery = NotificationDelivery.create!(
      notification_type: "payment_failed",
      record: @payment,
      recipient: "test.stalled@example.com",
      status: "failed",
      attempts_count: 1,
      last_attempted_at: 10.minutes.ago,
      last_error: "Net::ReadTimeout"
    )

    assert_enqueued_with(job: CustomerNotificationJob, args: ["payment_failed", "Payment", @payment.id]) do
      result = RecoverStalledNotificationsJob.perform_now
      assert_equal 1, result[:retried_failed]
    end
  end

  test "ignores delivered deliveries and exhausted attempts" do
    # Already delivered
    NotificationDelivery.create!(
      notification_type: "order_confirmation",
      record: @order,
      recipient: "test.stalled@example.com",
      status: "delivered",
      attempts_count: 1,
      last_attempted_at: 2.hours.ago,
      delivered_at: 2.hours.ago
    )

    # Exhausted attempts
    NotificationDelivery.create!(
      notification_type: "payment_requires_review",
      record: @order,
      recipient: "test.stalled@example.com",
      status: "failed",
      attempts_count: NotificationDelivery::MAX_ATTEMPTS,
      last_attempted_at: 2.hours.ago,
      last_error: "SMTP 550 Bad Recipient"
    )

    result = RecoverStalledNotificationsJob.perform_now
    assert_equal 0, result[:recovered_stalled]
    assert_equal 0, result[:retried_failed]
  end
end
