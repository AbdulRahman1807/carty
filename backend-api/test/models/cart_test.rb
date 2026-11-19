# test/models/cart_test.rb
# frozen_string_literal: true

require "test_helper"

class CartTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    # Ensure fresh cart state for setup
    @user.cart&.destroy
  end

  test "valid cart requires user and organization" do
    cart = Cart.new
    assert_not cart.valid?
    assert_includes cart.errors[:user], "must exist"
    assert_includes cart.errors[:organization], "must exist"
  end

  test "coverage 1: one user cannot create two carts for the same organization" do
    cart_1 = Cart.create!(user: @user, organization: @org)
    assert cart_1.persisted?

    cart_2 = Cart.new(user: @user, organization: @org)
    assert_not cart_2.valid?
    assert_includes cart_2.errors[:user_id], "already has a cart for this organization"
  end

  test "coverage 5: cart organization must match user organization" do
    other_org = Organization.create!(
      name: "Other Organization",
      slug: "other-org-#{SecureRandom.hex(4)}",
      is_active: true,
      status: "published"
    )

    cart = Cart.new(user: @user, organization: other_org)
    assert_not cart.valid?
    assert_includes cart.errors[:org_id], "must match user organization"
  end

  test "cart automatically infers org_id from user if omitted on creation" do
    cart = Cart.new(user: @user)
    assert cart.valid?
    assert_equal @user.org_id, cart.org_id
    cart.save!
    assert cart.persisted?
  end

  test "clear! removes all cart items" do
    cart = Cart.create!(user: @user, organization: @org)
    product = products(:tshirt)
    variant = product_variants(:tshirt_medium)

    cart.cart_items.create!(
      product: product,
      product_variant: variant,
      price: variant.price,
      quantity: 2,
      total: variant.price * 2
    )

    assert_equal 1, cart.cart_items.count
    cart.clear!
    assert_equal 0, cart.cart_items.reload.count
  end
end
