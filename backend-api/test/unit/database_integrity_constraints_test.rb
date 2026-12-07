# test/unit/database_integrity_constraints_test.rb
# frozen_string_literal: true

require "test_helper"

class DatabaseIntegrityConstraintsTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @cart = Cart.create!(user: @user, organization: @org)
    @order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      order_number: "ORD-TEST-#{SecureRandom.hex(4)}",
      subtotal: 100,
      total: 100
    )
  end

  # ===========================================================================
  # Foreign keys on reviews, coupons and coupon redemptions
  # ===========================================================================

  test "reviews, coupons and coupon redemptions have foreign keys to their parents" do
    keys = {
      reviews: %w[products users organizations orders],
      coupon_redemptions: %w[coupons orders users],
      coupons: %w[organizations],
    }
    keys.each do |table, parents|
      actual = ActiveRecord::Base.connection.foreign_keys(table).map(&:to_table)
      parents.each { |parent| assert_includes actual, parent, "#{table} should have a foreign key to #{parent}" }
    end
  end

  test "a review can't outlive its product in the database" do
    product = Product.new(name: "FK Tee", status: "active", org_id: @org.id, category: categories(:clothing))
    product.variants.build(name: "FK Tee M", sku: "FK-#{SecureRandom.hex(3)}", price: 100, stock: 1)
    product.save!
    Review.create!(product: product, user: @user, organization: @org, rating: 5, body: "Fine", status: "approved")

    assert_raises(ActiveRecord::InvalidForeignKey) do
      # In a savepoint, so the failed statement doesn't abort the test's transaction
      ActiveRecord::Base.transaction(requires_new: true) do
        ActiveRecord::Base.connection.execute("DELETE FROM products WHERE id = #{product.id.to_i}")
      end
    end
  end

  # ===========================================================================
  # DATA-02: ProductVariant Database Constraints
  # ===========================================================================

  test "DATA-02: database CHECK constraint prevents negative stock in product_variants" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE product_variants SET stock = -1 WHERE id = ?",
          @variant.id,
        ])
      )
    end
  end

  test "DATA-02: database CHECK constraint prevents negative price in product_variants" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE product_variants SET price = -10.50 WHERE id = ?",
          @variant.id,
        ])
      )
    end
  end

  # ===========================================================================
  # DATA-02: Orders Database Constraints
  # ===========================================================================

  test "DATA-02: database CHECK constraint prevents negative total in orders" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE orders SET total = -50.00 WHERE id = ?",
          @order.id,
        ])
      )
    end
  end

  test "DATA-02: database CHECK constraint prevents negative subtotal in orders" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE orders SET subtotal = -100.00 WHERE id = ?",
          @order.id,
        ])
      )
    end
  end

  test "DATA-02: database CHECK constraint prevents negative tax, shipping_fee, or discount in orders" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE orders SET tax = -1.00 WHERE id = ?",
          @order.id,
        ])
      )
    end

    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE orders SET shipping_fee = -10.00 WHERE id = ?",
          @order.id,
        ])
      )
    end

    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "UPDATE orders SET discount = -5.00 WHERE id = ?",
          @order.id,
        ])
      )
    end
  end

  # ===========================================================================
  # DATA-02: OrderItem Database Constraints
  # ===========================================================================

  test "DATA-02: database CHECK constraint prevents non-positive quantity in order_items" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO order_items (order_id, product_id, product_variant_id, price, quantity, total, created_at, updated_at) " \
          "VALUES (?, ?, ?, 100.00, 0, 0.00, NOW(), NOW())",
          @order.id, @product.id, @variant.id,
        ])
      )
    end
  end

  test "DATA-02: database CHECK constraint prevents negative price or total in order_items" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO order_items (order_id, product_id, product_variant_id, price, quantity, total, created_at, updated_at) " \
          "VALUES (?, ?, ?, -20.00, 1, -20.00, NOW(), NOW())",
          @order.id, @product.id, @variant.id,
        ])
      )
    end
  end

  # ===========================================================================
  # DATA-02: CartItem Database Constraints
  # ===========================================================================

  test "DATA-02: database CHECK constraint prevents non-positive quantity in cart_items" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO cart_items (cart_id, product_id, product_variant_id, price, quantity, total, created_at, updated_at) " \
          "VALUES (?, ?, ?, 100.00, 0, 0.00, NOW(), NOW())",
          @cart.id, @product.id, @variant.id,
        ])
      )
    end
  end

  test "DATA-02: database CHECK constraint prevents negative price or total in cart_items" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO cart_items (cart_id, product_id, product_variant_id, price, quantity, total, created_at, updated_at) " \
          "VALUES (?, ?, ?, -15.00, 1, -15.00, NOW(), NOW())",
          @cart.id, @product.id, @variant.id,
        ])
      )
    end
  end

  # ===========================================================================
  # DATA-02: Payments Database Constraints
  # ===========================================================================

  test "DATA-02: database CHECK constraint prevents non-positive amount in payments" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO payments (order_id, amount, status, created_at, updated_at) " \
          "VALUES (?, 0.00, 'pending', NOW(), NOW())",
          @order.id,
        ])
      )
    end

    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO payments (order_id, amount, status, created_at, updated_at) " \
          "VALUES (?, -50.00, 'pending', NOW(), NOW())",
          @order.id,
        ])
      )
    end
  end

  # ===========================================================================
  # DATA-03: CartItem Composite Unique Index & Concurrency
  # ===========================================================================

  test "DATA-03: composite unique index rejects duplicate cart items at database layer" do
    # Create the first valid item
    item_1 = CartItem.create!(
      cart: @cart,
      product: @product,
      product_variant: @variant,
      quantity: 1
    )
    assert item_1.persisted?

    # Attempting to insert a duplicate (cart_id, product_variant_id) via raw SQL must raise RecordNotUnique
    assert_raises(ActiveRecord::RecordNotUnique) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO cart_items (cart_id, product_id, product_variant_id, price, quantity, total, created_at, updated_at) " \
          "VALUES (?, ?, ?, ?, 2, ?, NOW(), NOW())",
          @cart.id, @product.id, @variant.id, @variant.price, @variant.price * 2,
        ])
      )
    end
  end

  test "DATA-03: CartItem model validation prevents duplicate item before database save" do
    CartItem.create!(
      cart: @cart,
      product: @product,
      product_variant: @variant,
      quantity: 1
    )

    duplicate = CartItem.new(
      cart: @cart,
      product: @product,
      product_variant: @variant,
      quantity: 2
    )

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:product_variant_id], "item already in cart"
  end

  test "DATA-03: Order model validates numericality of subtotal, tax, and shipping_fee" do
    order = Order.new(
      organization: @org,
      user: @user,
      order_number: "ORD-VAL-TEST-#{SecureRandom.hex(4)}",
      status: "pending",
      subtotal: -10,
      tax: -1,
      shipping_fee: -5,
      total: -16
    )

    assert_not order.valid?
    assert_includes order.errors[:subtotal], "must be greater than or equal to 0"
    assert_includes order.errors[:tax], "must be greater than or equal to 0"
    assert_includes order.errors[:shipping_fee], "must be greater than or equal to 0"
    assert_includes order.errors[:total], "must be greater than or equal to 0"
  end

  # ===========================================================================
  # DATA-03: Cart Composite Unique Index (user_id, org_id)
  # ===========================================================================

  test "DATA-03: composite unique index rejects duplicate carts for the same user and org at database layer" do
    assert @cart.persisted?

    # Raw SQL INSERT to bypass ActiveRecord validation layer and test PostgreSQL constraint directly
    assert_raises(ActiveRecord::RecordNotUnique) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO carts (user_id, org_id, created_at, updated_at) VALUES (?, ?, NOW(), NOW())",
          @user.id, @org.id,
        ])
      )
    end
  end
end
