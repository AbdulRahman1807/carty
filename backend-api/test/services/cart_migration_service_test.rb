# test/services/cart_migration_service_test.rb
# frozen_string_literal: true

require "test_helper"

class CartMigrationServiceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @cart = @user.cart || @user.create_cart!(organization: @org)
    @cart.cart_items.destroy_all

    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @variant.update_columns(stock: 20, price: 29.99)

    @variant_2 = ProductVariant.find_or_create_by!(sku: "TEE-L") do |v|
      v.product = @product
      v.name = "Large"
      v.price = 34.99
      v.stock = 15
      v.is_active = true
    end

    @other_org = Organization.find_or_create_by!(slug: "other-tenant") do |o|
      o.name = "Other Store"
      o.is_active = true
    end

    @other_category = Category.find_or_create_by!(name: "Other Cat", org_id: @other_org.id) do |c|
      c.is_active = true
    end

    @other_product = Product.find_by(name: "Other Shirt", org_id: @other_org.id) || Product.create!(
      name: "Other Shirt",
      organization: @other_org,
      category: @other_category,
      status: "active",
      variants_attributes: [
        { name: "Small", price: 19.99, stock: 10, sku: "OTHER-S", is_active: true },
      ]
    )

    @other_variant = @other_product.variants.first
  end

  test "migrates guest items into empty cart" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
      ],
      migration_id: "mig_test_1"
    )

    assert result.success
    assert_equal false, result.is_reused
    assert_equal 1, result.merged_items.size
    assert_equal 0, result.rejected_items.size
    assert_equal 1, @cart.cart_items.count

    item = @cart.cart_items.first
    assert_equal @product.id, item.product_id
    assert_equal @variant.id, item.product_variant_id
    assert_equal 2, item.quantity
    assert_equal 29.99, item.price.to_f
    assert_equal 59.98, item.total.to_f
  end

  test "merges quantities when variant already exists in authenticated cart" do
    # Pre-existing item in cart with quantity 3
    @cart.cart_items.create!(
      product: @product,
      product_variant: @variant,
      quantity: 3
    )

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
      ],
      migration_id: "mig_test_merge_existing"
    )

    assert result.success
    assert_equal 1, @cart.cart_items.count
    item = @cart.cart_items.first
    assert_equal 5, item.quantity, "Existing quantity 3 + guest quantity 2 must equal 5"
    assert_equal 149.95, item.total.to_f
  end

  test "different variants of same product remain separate line items" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
        { product_id: @product.id, product_variant_id: @variant_2.id, quantity: 1 },
      ],
      migration_id: "mig_test_multi_variant"
    )

    assert result.success
    assert_equal 2, @cart.cart_items.count
    assert_equal [2, 1], @cart.cart_items.order(:id).pluck(:quantity)
  end

  test "server authoritative pricing ignores client-submitted price and total" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        {
          product_id: @product.id,
          product_variant_id: @variant.id,
          quantity: 2,
          price: 0.01,
          total: 0.02,
        },
      ],
      migration_id: "mig_test_price_override"
    )

    assert result.success
    item = @cart.cart_items.first
    assert_equal 29.99, item.price.to_f, "Must use database price from variant, not client price"
    assert_equal 59.98, item.total.to_f, "Must calculate total from authoritative price"
  end

  test "idempotency: replaying same migration_id does not duplicate items or increment quantities" do
    mig_id = "mig_test_idempotent_#{SecureRandom.hex(4)}"

    # First execution
    first_result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
      ],
      migration_id: mig_id
    )

    assert first_result.success
    assert_equal false, first_result.is_reused
    assert_equal 1, @cart.cart_items.count
    assert_equal 2, @cart.cart_items.first.quantity

    # Second execution with identical migration_id
    second_result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
      ],
      migration_id: mig_id
    )

    assert second_result.success
    assert_equal true, second_result.is_reused, "Subsequent attempt must indicate reuse"
    assert_equal 1, @cart.cart_items.count, "Must not create additional line items"
    assert_equal 2, @cart.cart_items.first.quantity, "Must not increment quantity on idempotent retry"
  end

  test "tenant isolation: rejects product from another organization" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @other_product.id, product_variant_id: @other_variant.id, quantity: 1 },
      ],
      migration_id: "mig_test_cross_tenant"
    )

    assert result.success
    assert_equal 0, result.merged_items.size
    assert_equal 1, result.rejected_items.size
    assert_includes result.rejected_items.first[:reason], "not found or unavailable in this store"
    assert_equal 0, @cart.cart_items.count, "Cart must remain empty when foreign item is rejected"
  end

  test "variant belonging to another product is rejected" do
    # Attempt to pair @product with @other_variant
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @other_variant.id, quantity: 1 },
      ],
      migration_id: "mig_test_mismatched_variant"
    )

    assert result.success
    assert_equal 0, result.merged_items.size
    assert_equal 1, result.rejected_items.size
    assert_equal "Product variant not found", result.rejected_items.first[:reason]
    assert_equal 0, @cart.cart_items.count
  end

  test "stock adjustment: caps quantity to maximum available stock" do
    @variant.update_columns(stock: 3)

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 5 },
      ],
      migration_id: "mig_test_stock_cap"
    )

    assert result.success
    assert_equal 1, result.merged_items.size
    assert_equal 3, result.merged_items.first[:quantity_added]
    assert_equal true, result.merged_items.first[:adjusted]

    assert_equal 1, result.rejected_items.size
    assert_equal 2, result.rejected_items.first[:unfulfilled_quantity]

    assert_equal 1, @cart.cart_items.count
    assert_equal 3, @cart.cart_items.first.quantity
  end

  test "out of stock: rejects item completely when variant stock is 0" do
    @variant.update_columns(stock: 0)

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
      ],
      migration_id: "mig_test_out_of_stock"
    )

    assert result.success
    assert_equal 0, result.merged_items.size
    assert_equal 1, result.rejected_items.size
    assert_equal "Out of stock", result.rejected_items.first[:reason]
    assert_equal 0, @cart.cart_items.count
  end

  test "a product that is no longer on sale is not merged, whatever its status" do
    %w[inactive archived draft].each do |status|
      @product.update_columns(status: status)

      result = CartMigrationService.migrate_guest_cart(
        cart: @cart,
        items: [
          { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
        ],
        migration_id: "mig_test_status_#{status}"
      )

      assert result.success, status
      assert_equal 0, result.merged_items.size, status
      assert_equal "Product is not available for purchase", result.rejected_items.first[:reason], status
      assert_equal @product.name, result.rejected_items.first[:product_name], status
      assert_equal 0, @cart.cart_items.count, status
    end
  end

  test "a size that is switched off is not merged, and the other sizes still are" do
    @variant.update_columns(is_active: false)

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
        { product_id: @product.id, product_variant_id: @variant_2.id, quantity: 2 },
      ],
      migration_id: "mig_test_inactive_variant"
    )

    assert result.success
    assert_equal [@variant_2.id], result.merged_items.pluck(:product_variant_id)
    assert_equal 1, result.rejected_items.size
    assert_equal "Variant is not available for purchase", result.rejected_items.first[:reason]
    assert_equal @variant.name, result.rejected_items.first[:variant_name]
    assert_equal [@variant_2.id], @cart.cart_items.pluck(:product_variant_id)
  end

  test "rejects zero or negative quantities safely" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 0 },
        { product_id: @product.id, product_variant_id: @variant.id, quantity: -5 },
      ],
      migration_id: "mig_test_invalid_quantity"
    )

    assert result.success
    assert_equal 0, result.merged_items.size
    assert_equal 2, result.rejected_items.size
    assert_equal 0, @cart.cart_items.count
  end

  test "handles empty items list gracefully" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [],
      migration_id: "mig_test_empty"
    )

    assert result.success
    assert_equal 0, result.merged_items.size
    assert_equal 0, result.rejected_items.size
    assert_equal 0, @cart.cart_items.count
  end

  test "aggregates multiple occurrences of same variant in migration payload" do
    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 3 },
      ],
      migration_id: "mig_test_aggregate_duplicates"
    )

    assert result.success
    assert_equal 1, @cart.cart_items.count
    assert_equal 5, @cart.cart_items.first.quantity, "Duplicate entries in payload must be aggregated (2 + 3 = 5)"
    assert_equal 1, result.merged_items.size
    assert_equal 5, result.merged_items.first[:quantity_added]
  end

  test "includes product_name and variant_name in merged and rejected items" do
    @variant.update_columns(stock: 1)

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [
        { product_id: @product.id, product_variant_id: @variant.id, quantity: 3 },
      ],
      migration_id: "mig_test_metadata"
    )

    assert result.success
    assert_equal 1, result.merged_items.size
    merged = result.merged_items.first
    assert_equal "Classic Tee", merged[:product_name]
    assert_equal "Medium", merged[:variant_name]
    assert_equal 1, merged[:quantity_added]

    assert_equal 1, result.rejected_items.size
    rejected = result.rejected_items.first
    assert_equal "Classic Tee", rejected[:product_name]
    assert_equal "Medium", rejected[:variant_name]
    assert_equal 2, rejected[:unfulfilled_quantity]
    assert_equal 3, rejected[:requested_quantity]
  end

  test "rejects migration_id reuse across different organizations" do
    mig_id = "mig_cross_org_#{SecureRandom.hex(4)}"
    CartMigration.create!(
      cart: @cart,
      user: @user,
      organization: @other_org,
      migration_id: mig_id,
      status: "completed",
      source_items: [],
      merged_items: [],
      rejected_items: []
    )

    result = CartMigrationService.migrate_guest_cart(
      cart: @cart,
      items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
      migration_id: mig_id
    )

    assert_equal false, result.success
    assert_equal "Migration ID mismatch", result.error
    assert_equal :forbidden, result.status_code
  end

  test "concurrent migration requests for identical migration_id do not duplicate quantities" do
    mig_id = "mig_concurrency_#{SecureRandom.hex(6)}"
    items = [
      { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
    ]

    t1_holding_lock = Concurrent::Event.new
    t2_invoked = Concurrent::Event.new
    results = Concurrent::Array.new

    t_1 = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        cart_1 = Cart.find(@cart.id)
        cart_1.define_singleton_method(:with_lock) do |&block|
          super() do
            t1_holding_lock.set
            t2_invoked.wait(5)
            block.call
          end
        end

        results << CartMigrationService.migrate_guest_cart(
          cart: cart_1,
          items: items,
          migration_id: mig_id
        )
      end
    end

    t_2 = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        t1_holding_lock.wait(5)
        cart_2 = Cart.find(@cart.id)
        t2_invoked.set
        results << CartMigrationService.migrate_guest_cart(
          cart: cart_2,
          items: items,
          migration_id: mig_id
        )
      end
    end

    [t_1, t_2].each(&:join)

    assert_equal 2, results.size
    assert results.all?(&:success), "All concurrent requests should succeed (one original, one reused)"

    reused_count = results.count(&:is_reused)
    assert_equal 1, reused_count, "Exactly one request should be marked as reused"

    assert_equal 1, @cart.cart_items.reload.count
    assert_equal 2, @cart.cart_items.first.quantity, "Quantity must not be duplicated"
    assert_equal 1, CartMigration.where(migration_id: mig_id).count
  end
end
