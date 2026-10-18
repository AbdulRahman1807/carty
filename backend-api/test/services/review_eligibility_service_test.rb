require "test_helper"

class ReviewEligibilityServiceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  test "returns true when customer has a paid and confirmed order for the product" do
    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "confirmed",
      payment_status: "paid"
    )
    order.order_items.build(
      product: @product,
      product_variant: @variant,
      price: 29.99,
      quantity: 1,
      total: 29.99
    )
    order.save!

    assert ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
  end

  test "returns true for shipped and delivered orders" do
    %w[shipped delivered].each do |st|
      order = Order.new(
        org_id: @org.id,
        user: @user,
        shipping_address: "{}",
        status: st,
        payment_status: "paid"
      )
      order.order_items.build(
        product: @product,
        product_variant: @variant,
        price: 29.99,
        quantity: 1,
        total: 29.99
      )
      order.save!

      assert ReviewEligibilityService.verified_purchase?(user: @user, product: @product), "Order status #{st} should qualify"
      order.destroy
    end
  end

  test "returns false when order is unpaid or pending" do
    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "pending",
      payment_status: "unpaid"
    )
    order.order_items.build(
      product: @product,
      product_variant: @variant,
      price: 29.99,
      quantity: 1,
      total: 29.99
    )
    order.save!

    assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
  end

  test "returns false when order is cancelled or requires review" do
    %w[cancelled payment_requires_review].each do |st|
      order = Order.new(
        org_id: @org.id,
        user: @user,
        shipping_address: "{}",
        status: st,
        payment_status: "paid"
      )
      order.order_items.build(
        product: @product,
        product_variant: @variant,
        price: 29.99,
        quantity: 1,
        total: 29.99
      )
      order.save!

      assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
      order.destroy
    end
  end

  test "returns false when order is refunded" do
    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "confirmed",
      payment_status: "refunded"
    )
    order.order_items.build(
      product: @product,
      product_variant: @variant,
      price: 29.99,
      quantity: 1,
      total: 29.99
    )
    order.save!

    assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
  end

  test "returns false when order contains a different product" do
    other_cat = Category.create!(name: "Gear", organization: @org)
    other_product = Product.new(name: "Backpack", organization: @org, category: other_cat, status: "active")
    other_variant = other_product.variants.build(name: "Large", price: 80.0, stock: 10, sku: "BP-1")
    other_product.save!

    order = Order.new(
      org_id: @org.id,
      user: @user,
      shipping_address: "{}",
      status: "confirmed",
      payment_status: "paid"
    )
    order.order_items.build(
      product: other_product,
      product_variant: other_variant,
      price: 80.0,
      quantity: 1,
      total: 80.0
    )
    order.save!

    assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
  end

  test "returns false for guest user accounts" do
    guest = User.new(email_address: "guest-orders+default@example.local")
    assert_not ReviewEligibilityService.verified_purchase?(user: guest, product: @product)
  end
end
