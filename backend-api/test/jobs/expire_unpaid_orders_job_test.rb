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
    order = create_order_with_variant(3, 5.minutes.ago)
    assert_equal initial_stock - 3, @variant.reload.stock

    # Run 1
    result1 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result1[:expired]
    assert_equal initial_stock, @variant.reload.stock

    # Run 2
    result2 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result2[:expired]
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
    order1 = create_order_with_variant(1, 10.minutes.ago)
    order1.update_columns(order_number: "ORD-SIMULATED_FAULT-#{order1.id}")
    order2 = create_order_with_variant(1, 10.minutes.ago)

    result = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result[:expired] # order2 succeeded
    assert_equal 1, result[:errors]  # order1 handled gracefully without failing the batch
    assert_equal "cancelled", order2.reload.status
    assert_equal "pending", order1.reload.status
  end

  test "Case 6: temporary database failure can be retried safely" do
    order = create_order_with_variant(1, 5.minutes.ago)
    order.update_columns(order_number: "ORD-SIMULATED_FAULT-#{order.id}")

    # First attempt fails due to simulated database error
    result1 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 0, result1[:expired]
    assert_equal 1, result1[:errors]
    assert_equal "pending", order.reload.status
    assert_not order.inventory_released?

    # Clear fault condition (simulating DB reconnection)
    order.update_columns(order_number: "ORD-CLEARED-#{order.id}")

    # Second attempt succeeds
    result2 = ExpireUnpaidOrdersJob.perform_now
    assert_equal 1, result2[:expired]
    assert_equal 0, result2[:errors]
    assert_equal "cancelled", order.reload.status
    assert order.inventory_released?
  end

  test "Case 7: concurrent payment and expiration attempt produces a consistent state" do
    order = create_order_with_variant(2, 5.minutes.ago)
    stock_before = @variant.reload.stock

    # Simulate race: thread 1 simulates customer completing payment, thread 2 runs expiration
    t1 = Thread.new do
      order.with_lock do
        unless order.inventory_released?
          order.update!(status: "confirmed", payment_status: "paid")
        end
      end
    end

    t2 = Thread.new do
      ExpireUnpaidOrdersJob.perform_now
    end

    [t1, t2].each(&:join)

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
end
