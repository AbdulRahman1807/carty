require "test_helper"

class ExpireUnpaidOrdersJobTest < ActiveJob::TestCase
  setup do
    @user = users(:customer)
    @org = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  def create_order_with_variant(quantity = 2, expires_at = 10.minutes.ago)
    initial_stock = @variant.stock
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      expires_at: expires_at
    )
    # Simulate inventory decrement on checkout
    @variant.update!(stock: initial_stock - quantity)

    order.order_items.create!(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: @product.name,
      price: @variant.price,
      quantity: quantity
    )
    order.reload
  end

  test "Case 1: expired unpaid order releases inventory and transitions to cancelled" do
    initial_stock = @variant.stock
    order = create_order_with_variant(2, 5.minutes.ago)
    assert_equal initial_stock - 2, @variant.reload.stock

    result = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result[:expired]
    assert_equal 0, result[:errors]

    order.reload
    assert_equal "cancelled", order.status
    assert order.inventory_released?
    assert_equal initial_stock, @variant.reload.stock
  end

  test "Case 2: running the job twice does not restore inventory twice" do
    initial_stock = @variant.stock
    create_order_with_variant(3, 5.minutes.ago)
    assert_equal initial_stock - 3, @variant.reload.stock

    # Run 1
    result_1 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result_1[:expired]
    assert_equal initial_stock, @variant.reload.stock

    # Run 2
    result_2 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result_2[:expired]
    # Inventory must remain exactly initial_stock, NOT initial_stock + 3
    assert_equal initial_stock, @variant.reload.stock
  end

  test "Case 3: payment completed immediately before expiration is not cancelled" do
    initial_stock = @variant.stock
    order = create_order_with_variant(2, 5.minutes.ago)

    # Customer pays just before or during worker run
    order.update!(payment_status: "paid", status: "confirmed")

    result = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result[:expired]

    order.reload
    assert_equal "confirmed", order.status
    assert_equal "paid", order.payment_status
    assert_not order.inventory_released?
    assert_equal initial_stock - 2, @variant.reload.stock
  end

  test "Case 4: unexpired orders are left untouched" do
    initial_stock = @variant.stock
    order = create_order_with_variant(2, 25.minutes.from_now)

    result = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result[:expired]

    order.reload
    assert_equal "pending", order.status
    assert_equal "unpaid", order.payment_status
    assert_not order.inventory_released?
    assert_equal initial_stock - 2, @variant.reload.stock
  end

  test "Case 5: one malformed order does not prevent processing other expired orders" do
    order_1 = create_order_with_variant(1, 10.minutes.ago)
    order_1.update_columns(order_number: "ORD-SIMULATED_FAULT-#{order_1.id}")
    order_2 = create_order_with_variant(1, 10.minutes.ago)

    result = nil
    # The failure is still reported (error tracking), though the batch goes on.
    assert_error_reported(ActiveRecord::StatementInvalid) { result = ExpireUnpaidOrdersJob.perform_now }
    assert_equal 1, result[:expired] # order2 succeeded
    assert_equal 1, result[:errors]  # order1 handled gracefully without failing the batch
    assert_equal "cancelled", order_2.reload.status
    assert_equal "pending", order_1.reload.status
  end

  test "Case 6: temporary database failure can be retried safely" do
    order = create_order_with_variant(1, 5.minutes.ago)
    order.update_columns(order_number: "ORD-SIMULATED_FAULT-#{order.id}")

    # First attempt fails due to simulated database error
    result_1 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result_1[:expired]
    assert_equal 1, result_1[:errors]
    assert_equal "pending", order.reload.status
    assert_not order.inventory_released?

    # Clear fault condition (simulating DB reconnection)
    order.update_columns(order_number: "ORD-CLEARED-#{order.id}")

    # Second attempt succeeds
    result_2 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result_2[:expired]
    assert_equal 0, result_2[:errors]
    assert_equal "cancelled", order.reload.status
    assert order.inventory_released?
  end

  test "Case 7: concurrent payment and expiration attempt produces a consistent state" do
    order = create_order_with_variant(2, 5.minutes.ago)
    stock_before = @variant.reload.stock

    # Simulate race: thread 1 simulates customer completing payment, thread 2 runs expiration
    t_1 = Thread.new do
      order.with_lock do
        unless order.inventory_released?
          order.update!(status: "confirmed", payment_status: "paid")
        end
      end
    end

    t_2 = Thread.new do
      ExpireUnpaidOrdersJob.perform_now
    end

    [t_1, t_2].each(&:join)

    order.reload
    # State must be fully consistent:
    # Either order became confirmed/paid (inventory NOT released),
    # OR order became cancelled (inventory released). Never corrupted or double-allocated!
    if order.status == "confirmed"
      assert_equal "paid", order.payment_status
      assert_not order.inventory_released?
      assert_equal stock_before, @variant.reload.stock
    else
      assert_equal "cancelled", order.status
      assert order.inventory_released?
      assert_equal stock_before + 2, @variant.reload.stock
    end
  end

  test "Case 8: batch_size limit strictly bounds processing scope (JOB-01)" do
    # Create 4 expired orders with staggered expiration times
    orders = 4.times.map do |i|
      create_order_with_variant(1, (20 - (i * 2)).minutes.ago)
    end

    # Request batch_size of exactly 2
    result = ExpireUnpaidOrdersJob.perform_now(2)

    assert_equal 2, result[:processed], "Must process exactly batch_size candidates"
    assert_equal 2, result[:expired], "Must expire exactly batch_size candidates"
    assert_equal 0, result[:errors]

    # Verify that exactly 2 were cancelled and 2 remain pending
    cancelled_count = orders.count { |o| o.reload.status == "cancelled" }
    pending_count = orders.count { |o| o.reload.status == "pending" }
    assert_equal 2, cancelled_count
    assert_equal 2, pending_count
  end

  test "Case 9: candidates are deterministically ordered by expires_at ASC (JOB-01)" do
    # Create 3 expired orders with distinct expiration timestamps:
    # order_oldest (1 hour ago), order_middle (30 mins ago), order_newest (5 mins ago)
    order_oldest = create_order_with_variant(1, 60.minutes.ago)
    order_middle = create_order_with_variant(1, 30.minutes.ago)
    order_newest = create_order_with_variant(1, 5.minutes.ago)

    # Process single candidate (batch_size: 1)
    result = ExpireUnpaidOrdersJob.perform_now(1)
    assert_equal 1, result[:expired]

    # The oldest expired order MUST have been processed first
    assert_equal "cancelled", order_oldest.reload.status, "Oldest expired order must be prioritized"
    assert_equal "pending", order_middle.reload.status
    assert_equal "pending", order_newest.reload.status

    # Process next candidate (batch_size: 1)
    result_2 = ExpireUnpaidOrdersJob.perform_now(1)
    assert_equal 1, result_2[:expired]
    assert_equal "cancelled", order_middle.reload.status, "Second oldest expired order must be prioritized"
    assert_equal "pending", order_newest.reload.status
  end

  test "Case 10: non-numeric or negative batch_size falls back safely to default without warnings (JOB-01)" do
    create_order_with_variant(1, 10.minutes.ago)

    # Negative batch size falls back safely
    result_neg = ExpireUnpaidOrdersJob.perform_now(-5)
    assert_equal 1, result_neg[:expired]
    assert_equal 0, result_neg[:errors]

    # Nil batch size falls back safely
    create_order_with_variant(1, 10.minutes.ago)
    result_nil = ExpireUnpaidOrdersJob.perform_now(nil)
    assert_equal 1, result_nil[:expired]
    assert_equal 0, result_nil[:errors]

    # String numeric batch size parses correctly
    create_order_with_variant(1, 10.minutes.ago)
    result_str = ExpireUnpaidOrdersJob.perform_now("1")
    assert_equal 1, result_str[:expired]
    assert_equal 0, result_str[:errors]

    # Enormous batch size is safely capped to MAX_BATCH_SIZE (1000)
    create_order_with_variant(1, 10.minutes.ago)
    result_max = ExpireUnpaidOrdersJob.perform_now(999_999)
    assert_equal 1, result_max[:expired]
    assert_equal 0, result_max[:errors]
  end
end
