require "test_helper"

# Cancellation and return refunds are queued with the state change and issued by a job.
class BackgroundRefundsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @admin = users(:admin)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
    @order = Order.create!(user: @customer, organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    @order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: 500, quantity: 2, total: 1000)
    @order.update_columns(status: "confirmed", payment_status: "paid", total: 1000, subtotal: 1000,
                          invoice_number: "BG/#{SecureRandom.hex(3)}", invoiced_at: Time.current)
    @payment = completed_payment(@order, 1000, created_at: 2.hours.ago)
  end

  def completed_payment(order, amount, created_at: Time.current, **attrs)
    order.payments.create!({ provider: "razorpay", payment_reference: "order_bg_#{SecureRandom.hex(4)}",
                             gateway_payment_id: "pay_bg_#{SecureRandom.hex(4)}", amount: amount, currency: "INR",
                             status: "completed", created_at: created_at, }.merge(attrs))
  end

  # ---------------------------------------------------------------- cancellation

  test "cancelling a paid order queues one refund job for the full payment" do
    assert_enqueued_with(job: CancellationRefundJob, args: [@order.id, @admin.id]) do
      result = OrderCancellationService.cancel!(@order, actor: @admin, reason: "Out of stock")
      assert_equal BigDecimal("1000"), result[:refund_amount]
    end
  end

  test "a cancellation refund Razorpay turns down tells the store team" do
    OrderCancellationService.cancel!(@order, actor: @admin)
    refusing = Object.new
    refusing.define_singleton_method(:refund_payment) { |**| raise RazorpayGateway::ClientError.new("Insufficient balance", http_code: 400) }

    RazorpayGateway.stub(:for_store, refusing) { CancellationRefundJob.perform_now(@order.id, @admin.id) }

    op = @payment.refund_operations.sole
    assert_equal "failed", op.status
    assert_enqueued_with(job: NotificationJob, args: ["staff_refund_attention", "RefundOperation", op.id, {}, ""])
  end

  test "a cancellation refund refused before it starts is reported" do
    OrderCancellationService.cancel!(@order, actor: @admin)
    @payment.update_columns(financial_discrepancy: true)

    assert_error_reported(RefundService::AutomaticRefundRefused) { CancellationRefundJob.perform_now(@order.id, @admin.id) }
    assert_empty @payment.refund_operations.reload
  end

  test "cancelling an unpaid order queues no refund" do
    unpaid = Order.create!(user: @customer, organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    assert_no_enqueued_jobs(only: CancellationRefundJob) do
      assert_equal 0, OrderCancellationService.cancel!(unpaid, actor: @customer)[:refund_amount]
    end
  end

  test "the cancellation refund is issued once, however many times the job runs" do
    OrderCancellationService.cancel!(@order, actor: @admin)
    2.times { CancellationRefundJob.perform_now(@order.id, @admin.id) }

    refunds = @payment.refund_operations.reload
    assert_equal 1, refunds.size
    assert_equal BigDecimal("1000"), refunds.first.amount
    assert_equal "processed", refunds.first.status
    assert_equal "refunded", @order.reload.payment_status
  end

  test "an order that isn't cancelled is never refunded by the job" do
    assert_nil OrderCancellationService.issue_refund!(@order, actor: @admin)
    assert_empty @payment.refund_operations.reload
  end

  test "the cancellation refunds the order's own payment, never a duplicate payment" do
    duplicate = completed_payment(@order, 1000, duplicate_of_payment_id: @payment.id, requires_manual_review: true)
    OrderCancellationService.cancel!(@order, actor: @admin)
    perform_enqueued_jobs(only: CancellationRefundJob)

    assert_equal 1, @payment.refund_operations.reload.size
    assert_empty duplicate.refund_operations.reload, "duplicates are refunded through their own flow"
  end

  # ---------------------------------------------------------------- returns

  def received_return(refund_amount: nil)
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: @order, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @admin)
    [order_return, -> { OrderReturnService.receive_and_complete!(order_return: order_return.reload, admin: @admin, refund_amount: refund_amount) }]
  end

  test "receiving a return queues its refund, which is issued once" do
    order_return, receive = received_return
    assert_enqueued_with(job: ReturnRefundJob, args: [order_return.id, @admin.id]) { receive.call }

    2.times { ReturnRefundJob.perform_now(order_return.id, @admin.id) }
    refunds = @payment.refund_operations.reload
    assert_equal 1, refunds.size
    assert_equal order_return.reload.refund_amount, refunds.first.amount
  end

  test "a return received with no refund queues none" do
    _order_return, receive = received_return(refund_amount: 0)
    assert_no_enqueued_jobs(only: ReturnRefundJob) { receive.call }
  end

  test "a return that hasn't been received is never refunded by the job" do
    order_return, _receive = received_return
    assert_nil OrderReturnService.issue_refund!(order_return.reload, actor: @admin)
    assert_empty @payment.refund_operations.reload
  end
end
