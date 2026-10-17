require "test_helper"

class OrderTest < ActiveSupport::TestCase
  setup do
    @user = users(:customer)
    @org = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  def create_order_with_items(quantity = 2)
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}"
    )

    order.order_items.create!(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: @product.name,
      price: @variant.price,
      quantity: quantity
    )

    order
  end

  test "release_inventory! restores stock and marks inventory_released as true" do
    initial_stock = @variant.stock
    order = create_order_with_items(3)

    assert_not order.inventory_released?
    result = order.release_inventory!

    assert result
    assert order.inventory_released?
    assert_equal initial_stock + 3, @variant.reload.stock
  end

  test "release_inventory! is strictly idempotent and never restores stock twice" do
    initial_stock = @variant.stock
    order = create_order_with_items(3)

    assert order.release_inventory!
    assert_equal initial_stock + 3, @variant.reload.stock

    # Second call must return false and not increment stock
    assert_not order.release_inventory!
    assert_equal initial_stock + 3, @variant.reload.stock
  end

  test "expire! releases inventory and cancels the order" do
    initial_stock = @variant.stock
    order = create_order_with_items(2)

    assert order.expire!
    assert_equal "cancelled", order.status
    assert order.inventory_released?
    assert_equal initial_stock + 2, @variant.reload.stock
  end

  test "expired? returns true only when pending and past expires_at" do
    order = create_order_with_items(1)
    order.update!(expires_at: 10.minutes.ago)

    assert order.expired?

    order.update!(status: "confirmed")
    assert_not order.expired?
  end
end
