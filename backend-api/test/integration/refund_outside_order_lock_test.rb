require "test_helper"

# Cancelling a paid order or receiving a return must not hold the order's row lock while
# Razorpay processes the refund: a slow gateway would otherwise block every other update to the
# order (payment webhooks, admin actions) for the length of the HTTP call. These tests commit
# real rows and use separate connections, so they observe the actual database locks.
class RefundOutsideOrderLockTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  setup do
    suffix = SecureRandom.hex(4)
    @org = Organization.create!(name: "Lock Test #{suffix}", slug: "lock-test-#{suffix}", is_active: true, status: "published",
                                business_settings: { "gst_state" => "Karnataka" })
    @admin = User.create!(email_address: "lock-admin-#{suffix}@example.com", password: "password123", role: "owner", organization: @org)
    @customer = User.create!(email_address: "lock-cust-#{suffix}@example.com", password: "password123", role: "customer", organization: @org)
    category = Category.create!(name: "Lock Cat #{suffix}", organization: @org)
    @product = Product.new(name: "Lock Tee #{suffix}", category: category, organization: @org, status: "active")
    @product.variants.build(name: "M", sku: "LOCK-#{suffix}", price: 500, stock: 10, is_active: true)
    @product.save!
    @variant = @product.variants.first
    @order = Order.create!(user: @customer, organization: @org, shipping_address: { email: @customer.email_address }.to_json)
    @order.order_items.create!(product: @product, product_variant: @variant, product_name: @product.name, price: 500, quantity: 1, total: 500)
    @order.update_columns(status: "confirmed", payment_status: "paid", total: 500, subtotal: 500,
                          invoice_number: "LOCK/#{suffix}", invoiced_at: Time.current)
    @payment = @order.payments.create!(provider: "razorpay", payment_reference: "order_lock_#{suffix}", gateway_payment_id: "pay_lock_#{suffix}",
                                       amount: 500, currency: "INR", status: "completed")
  end

  teardown do
    order_ids = Order.where(org_id: @org.id).pluck(:id)
    payment_ids = Payment.where(order_id: order_ids).pluck(:id)
    refund_ids = RefundOperation.where(payment_id: payment_ids).pluck(:id)
    ActivityEvent.where(org_id: @org.id).delete_all
    CreditNote.where(order_id: order_ids).delete_all
    NotificationDelivery.where(record_type: "Order", record_id: order_ids).delete_all
    NotificationDelivery.where(record_type: "RefundOperation", record_id: refund_ids).delete_all
    NotificationDelivery.where(record_type: "OrderReturn", record_id: OrderReturn.where(order_id: order_ids).select(:id)).delete_all
    PaymentEvent.where(payment_id: payment_ids).delete_all
    RefundOperation.where(id: refund_ids).delete_all
    OrderReturnItem.where(order_return_id: OrderReturn.where(order_id: order_ids).select(:id)).delete_all
    OrderReturn.where(order_id: order_ids).delete_all
    Payment.where(id: payment_ids).delete_all
    OrderFulfillmentEvent.where(order_id: order_ids).delete_all
    OrderItem.where(order_id: order_ids).delete_all
    Order.where(id: order_ids).delete_all
    InvoiceSequence.where(org_id: @org.id).delete_all
    ProductVariant.where(product_id: @product&.id).delete_all
    Product.where(org_id: @org.id).delete_all
    Category.where(org_id: @org.id).delete_all
    Cart.where(user_id: [@admin&.id, @customer&.id]).delete_all
    User.where(org_id: @org.id).delete_all
    Organization.where(id: @org.id).delete_all
  end

  # Runs the refund job on its own connection with a Razorpay call that blocks until released,
  # and checks that meanwhile another connection can lock the order without waiting.
  def assert_order_unlocked_during_refund(job_class, job_args)
    in_gateway = Queue.new
    release = Queue.new
    gateway = FakeRazorpayGateway.new
    gateway.define_singleton_method(:refund_payment) do |**kwargs|
      in_gateway << true
      release.pop
      FakeRazorpayGateway.instance_method(:refund_payment).bind_call(self, **kwargs)
    end

    RazorpayGateway.stub(:for_store, gateway) do
      worker = Thread.new { ActiveRecord::Base.connection_pool.with_connection { job_class.perform_now(*job_args) } }
      Timeout.timeout(10) { in_gateway.pop }

      locked = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          Order.transaction { Order.lock("FOR UPDATE NOWAIT").find(@order.id) }
          :acquired
        rescue ActiveRecord::LockWaitTimeout, ActiveRecord::StatementInvalid => e
          e
        end
      end.value
      release << true
      worker.join(10)

      assert_equal :acquired, locked, "the order row was locked while Razorpay processed the refund"
    end
  end

  test "cancelling a paid order refunds it without holding the order lock during the Razorpay call" do
    result = OrderCancellationService.cancel!(@order, actor: @admin, reason: "Out of stock")
    assert_equal BigDecimal("500"), result[:refund_amount]
    assert_not RefundOperation.exists?(payment_id: @payment.id), "the request itself makes no refund call"

    assert_order_unlocked_during_refund(CancellationRefundJob, [@order.id, @admin.id])

    refund = RefundOperation.find_by!(payment_id: @payment.id)
    assert_equal "processed", refund.status
    assert_equal BigDecimal("500"), refund.amount
    assert_equal OrderCancellationService.refund_idempotency_key(@order, @payment), refund.idempotency_key
  end

  test "receiving a return refunds it without holding the order lock during the Razorpay call" do
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: @order, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @admin)
    OrderReturnService.receive_and_complete!(order_return: order_return.reload, admin: @admin)
    assert_not RefundOperation.exists?(payment_id: @payment.id), "the request itself makes no refund call"

    assert_order_unlocked_during_refund(ReturnRefundJob, [order_return.id, @admin.id])

    refund = RefundOperation.find_by!(payment_id: @payment.id)
    assert_equal "processed", refund.status
    assert_equal order_return.reload.refund_amount, refund.amount
  end
end
