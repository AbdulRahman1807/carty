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

  test "an order is still created when its first timeline event can't be saved, and the error is reported" do
    failing_save = ->(*) { raise ActiveRecord::RecordInvalid }
    order = nil

    error = assert_error_reported(ActiveRecord::RecordInvalid) do
      OrderFulfillmentEvent.stub(:new, failing_save) { order = create_order_with_items }
    end

    assert order.persisted?
    assert_equal({ order_id: order.id }, error.context.slice(:order_id))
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

  # =========================================================================
  # PHASE 2: HISTORICAL ORDER FINANCIAL INTEGRITY REGRESSION TESTS
  # =========================================================================

  test "updating unrelated order attribute preserves historical financial totals" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: { address: "123 Street", city: "Bengaluru", state: "Karnataka", zip_code: "560001" }.to_json,
      subtotal: 100.0,
      discount: 10.0,
      shipping_fee: 50.0,
      tax: 16.2,
      total: 156.2,
      pricing_details: {
        "currency" => "INR",
        "subtotal" => 100.0,
        "discount" => 10.0,
        "shipping_fee" => 50.0,
        "tax" => 16.2,
        "total" => 156.2,
        "tax_details" => { "rate" => 0.18 },
        "shipping_details" => { "rule_applied" => "standard_flat_rate" },
      }
    )

    # Modify an unrelated attribute (fulfillment metadata)
    order.update!(
      carrier_name: "BlueDart",
      tracking_number: "BD99887766",
      tracking_url: "https://bluedart.com/track/BD99887766",
      shipped_at: Time.current
    )

    reloaded = order.reload
    assert_equal 100.0, reloaded.subtotal.to_f
    assert_equal 10.0, reloaded.discount.to_f
    assert_equal 50.0, reloaded.shipping_fee.to_f
    assert_equal 16.2, reloaded.tax.to_f
    assert_equal 156.2, reloaded.total.to_f
    assert_equal 156.2, reloaded.pricing_details["total"].to_f
    assert_equal "BD99887766", reloaded.tracking_number
  end

  test "changing store shipping settings and tax configuration does not silently reprice historical orders on save" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: { address: "123 Street", city: "Bengaluru", state: "Karnataka", zip_code: "560001" }.to_json,
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: {
        "currency" => "INR",
        "subtotal" => 100.0,
        "discount" => 0.0,
        "shipping_fee" => 50.0,
        "tax" => 18.0,
        "total" => 168.0,
        "tax_details" => { "rate" => 0.18 },
        "shipping_details" => { "rule_applied" => "standard_flat_rate" },
      }
    )

    # Store changes business settings (e.g., shipping rate jumps from 50 to 150, tax rate changes to 28%)
    @org.update!(business_settings: {
      "shipping_flat_rate" => 150.0,
      "tax_rate" => 0.40,
    })

    # Saving or updating the historical order must NOT reprice it using the new settings
    order.update!(status: "confirmed")
    order.update!(status: "processing")

    reloaded = order.reload
    assert_equal 50.0, reloaded.shipping_fee.to_f, "Historical shipping fee must not be altered by store settings change"
    assert_equal 18.0, reloaded.tax.to_f, "Historical tax must not be altered by store tax rate change"
    assert_equal 168.0, reloaded.total.to_f, "Historical total must remain strictly preserved"
  end

  test "changing catalog product variant prices does not alter existing order items or order total" do
    order = create_order_with_items(2) # 2 items at @variant.price (25.0 each -> subtotal 50.0)
    original_item = order.order_items.first
    original_price = original_item.price.to_f
    original_item_total = original_item.total.to_f

    # Catalog price quadruples
    @variant.update!(price: 199.99)

    # Update lifecycle status on the order
    order.update!(status: "confirmed", payment_status: "paid")

    reloaded_item = order.order_items.reload.first
    assert_equal original_price, reloaded_item.price.to_f, "Historical order item snapshot price must not change"
    assert_equal original_item_total, reloaded_item.total.to_f, "Historical order item line total must not change"
  end

  test "recalculate_totals returns false and does not mutate already locked and priced orders" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 200.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 36.0,
      total: 286.0,
      pricing_details: { "total" => 286.0 }
    )

    assert order.financial_locked?
    assert_equal false, order.recalculate_totals

    reloaded = order.reload
    assert_equal 286.0, reloaded.total.to_f
    assert_equal 200.0, reloaded.subtotal.to_f
  end

  test "a locked order's zero amounts can't be emptied" do
    order = create_order_with_items
    order.update_columns(status: "confirmed", payment_status: "paid", shipping_fee: 0, tax: 0)
    order.reload

    assert_not order.update(shipping_fee: nil, tax: nil)

    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: shipping_fee, tax)"
    assert_equal [0, 0], Order.where(id: order.id).pick(:shipping_fee, :tax)
  end

  test "an order's tax and shipping fee are required, by the model and the database" do
    order = create_order_with_items

    assert_not order.update(tax: nil, shipping_fee: nil)
    assert order.errors[:tax].any?
    assert order.errors[:shipping_fee].any?
    assert_raises(ActiveRecord::NotNullViolation) { order.update_columns(shipping_fee: nil) }
  end

  test "financial mutation validation rejects attempts to alter financial fields on locked orders" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )

    # Attempting to mutate total on locked order
    order.total = 10.0
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: total)"

    # Attempting to mutate subtotal on locked order
    order.reload
    order.subtotal = 50.0
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: subtotal)"

    # Non-financial lifecycle update must succeed
    order.reload
    order.status = "processing"
    assert order.valid?
    assert order.save
  end

  test "legitimate order lifecycle transitions preserve financial invariants" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )

    # Transition to confirmed & paid
    order.update!(status: "confirmed", payment_status: "paid")
    assert_equal 168.0, order.reload.total.to_f

    # Transition to processing
    order.update!(status: "processing")
    assert_equal 168.0, order.reload.total.to_f

    # Transition to shipped
    order.update!(status: "shipped", tracking_number: "TRK123")
    assert_equal 168.0, order.reload.total.to_f

    # Transition to delivered
    order.update!(status: "delivered")
    assert_equal 168.0, order.reload.total.to_f

    # Transition to refunded
    order.update!(payment_status: "refunded")
    assert_equal 168.0, order.reload.total.to_f
  end

  test "PricingService.calculate_order preserves historical shipping and tax snapshots when store settings drift" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: { address: "123 Street", city: "Bengaluru", state: "Karnataka", zip_code: "560001" }.to_json,
      subtotal: 100.0,
      discount: 10.0,
      shipping_fee: 50.0,
      tax: 16.2,
      total: 156.2,
      pricing_details: {
        "currency" => "INR",
        "subtotal" => 100.0,
        "discount" => 10.0,
        "shipping_fee" => 50.0,
        "tax" => 16.2,
        "total" => 156.2,
        "tax_details" => { "rate" => 0.18 },
        "shipping_details" => { "rule_applied" => "standard_flat_rate" },
      }
    )

    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Historical Item",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    order.save!

    # Drift store settings
    @org.update!(business_settings: {
      "shipping_flat_rate" => 200.0,
      "tax_rate" => 0.40,
    })

    result = PricingService.calculate_order(order)
    assert_equal 100.0, result[:subtotal]
    assert_equal 10.0, result[:discount]
    assert_equal 50.0, result[:shipping_fee], "Historical shipping fee must be preserved from pricing_details"
    assert_equal 16.2, result[:tax], "Historical tax rate must be preserved from pricing_details"
    assert_equal 156.2, result[:total]
    assert_equal "standard_flat_rate", result[:pricing_details]["shipping_details"]["rule_applied"]
  end

  test "cannot mutate price, quantity, or variant of order items on a paid or locked order" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Original Shirt",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    order.save!

    item = order.order_items.first

    # Attempt to change price
    item.price = 10.0
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: price)"

    # Attempt to change quantity
    item.reload
    item.quantity = 5
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: quantity)"

    # Attempt to change product name
    item.reload
    item.product_name = "Tampered Shirt"
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: product_name)"

    # Persistence attempt raises error and rolls back
    item.reload
    assert_raises(ActiveRecord::RecordInvalid) do
      item.update!(price: 1.0)
    end
    assert_equal 50.0, item.reload.price.to_f
    assert_equal 168.0, order.reload.total.to_f
  end

  test "cannot destroy order items on a paid or locked order directly" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Original Shirt",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    order.save!

    item = order.order_items.first

    assert_no_difference "OrderItem.count" do
      result = item.destroy
      assert_equal false, result
    end

    assert_includes item.errors[:base], "Cannot remove items from an order with established financial terms"
    assert OrderItem.exists?(item.id)
  end

  test "cannot add order items to an already priced or locked order" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Original Shirt",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    order.save!
    order.reload

    assert_raises(ActiveRecord::RecordInvalid) do
      order.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Added Item",
        price: 25.0,
        quantity: 1
      )
    end
    assert_equal 1, order.order_items.count
  end

  test "cascading deletion of parent order succeeds and cleans up line items" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Original Shirt",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    order.save!

    order_id = order.id
    item_id = order.order_items.first.id

    assert_difference "Order.count", -1 do
      assert_difference "OrderItem.count", -1 do
        order.destroy!
      end
    end

    assert_not Order.exists?(order_id)
    assert_not OrderItem.exists?(item_id)
  end

  test "rejects changing financial attributes while transitioning to confirmed or paid in same update" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )

    # Attempt to change total while confirming and paying
    assert_not order.update(status: "confirmed", payment_status: "paid", total: 10.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: total)"

    reloaded = order.reload
    assert_equal 168.0, reloaded.total.to_f
    assert_equal "pending", reloaded.status
    assert_equal "unpaid", reloaded.payment_status
  end

  test "rejects changing financial attributes on an existing priced pending order before payment" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "subtotal" => 100.0, "total" => 168.0 }
    )

    # Cannot mutate total
    assert_not order.update(total: 5.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: total)"

    # Cannot mutate subtotal
    order.reload
    assert_not order.update(subtotal: 50.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: subtotal)"

    # Cannot mutate discount
    order.reload
    assert_not order.update(discount: 50.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: discount)"

    # Cannot mutate shipping_fee
    order.reload
    assert_not order.update(shipping_fee: 0.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: shipping_fee)"

    # Cannot mutate tax
    order.reload
    assert_not order.update(tax: 0.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: tax)"

    # Cannot mutate pricing_details
    order.reload
    assert_not order.update(pricing_details: { "total" => 5.0 })
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: pricing_details)"

    assert_equal 168.0, order.reload.total.to_f
  end

  test "allows legitimate initial order pricing and subsequent payment confirmation" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Initial Shirt",
      price: 50.0,
      quantity: 2,
      total: 100.0
    )
    assert order.save!
    assert order.persisted?
    assert_equal 168.0, order.total.to_f

    # Subsequent payment confirmation without modifying financial terms succeeds
    assert order.update(status: "confirmed", payment_status: "paid")
    assert_equal "confirmed", order.reload.status
    assert_equal "paid", order.payment_status
    assert_equal 168.0, order.total.to_f
  end

  test "allows legitimate status, fulfillment, cancellation, and refund transitions without financial tampering" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: { "total" => 168.0 }
    )

    # 1. Payment confirmation
    assert order.update(status: "confirmed", payment_status: "paid")

    # 2. Fulfillment transitions
    assert order.update(status: "processing")
    assert order.update(status: "shipped", tracking_number: "TRK-VALID-123")
    assert order.update(status: "delivered")

    # 3. Return and refund transitions (an approved return ends "returned", never "cancelled")
    assert order.update(status: "return_requested")
    assert order.update(status: "return_approved")
    assert_not order.update(status: "cancelled")
    order.restore_attributes
    assert order.update(status: "returned", payment_status: "refunded")

    assert_equal 168.0, order.reload.total.to_f
    assert_equal "returned", order.status
    assert_equal "refunded", order.payment_status
  end

  test "zero-total order with established pricing terms is financially locked and rejects mutation of financial fields" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 100.0,
      shipping_fee: 0.0,
      tax: 0.0,
      total: 0.0,
      pricing_details: {
        "currency" => "INR",
        "subtotal" => 100.0,
        "discount" => 100.0,
        "shipping_fee" => 0.0,
        "tax" => 0.0,
        "total" => 0.0,
      }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Free Shirt",
      price: 100.0,
      quantity: 1,
      total: 100.0
    )
    order.save!

    assert order.checkout_terms_established?
    assert order.financial_locked?

    # 1. Attempt to mutate total
    order.total = 15.0
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: total)"

    # 2. Attempt to mutate discount
    order.reload
    order.discount = 50.0
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: discount)"

    # 3. Attempt to mutate subtotal
    order.reload
    order.subtotal = 50.0
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: subtotal)"

    # 4. Attempt to mutate pricing_details
    order.reload
    order.pricing_details = { "total" => 20.0 }
    assert_not order.valid?
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: pricing_details)"

    # 5. Attempt simultaneous transition to confirmed/paid and financial tampering
    order.reload
    assert_not order.update(status: "confirmed", payment_status: "paid", total: 10.0)
    assert_includes order.errors[:base], "Financial terms are immutable for locked order (attempted to modify: total)"

    # 6. Legitimate lifecycle transitions without financial tampering succeed
    order.reload
    assert order.update(status: "confirmed", payment_status: "paid")
    assert_equal 0.0, order.reload.total.to_f
    assert_equal "confirmed", order.status
    assert_equal "paid", order.payment_status

    assert order.update(status: "shipped")
    assert order.update(status: "delivered")
    assert_equal "delivered", order.reload.status
    assert_equal 0.0, order.total.to_f
  end

  test "zero-total order with established pricing terms protects line items against mutation and deletion" do
    order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 100.0,
      shipping_fee: 0.0,
      tax: 0.0,
      total: 0.0,
      pricing_details: {
        "currency" => "INR",
        "subtotal" => 100.0,
        "discount" => 100.0,
        "total" => 0.0,
      }
    )
    order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Original Free Item",
      price: 100.0,
      quantity: 1,
      total: 100.0
    )
    order.save!

    item = order.order_items.first

    # 1. Cannot mutate price on zero-total order item
    item.price = 50.0
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: price)"

    # 2. Cannot mutate quantity on zero-total order item
    item.reload
    item.quantity = 10
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: quantity)"

    # 3. Cannot mutate product_name on zero-total order item
    item.reload
    item.product_name = "Tampered Free Item"
    assert_not item.valid?
    assert_includes item.errors[:base], "Line items are immutable for locked order (attempted to modify: product_name)"

    # 4. Cannot destroy line item directly
    item.reload
    assert_no_difference "OrderItem.count" do
      result = item.destroy
      assert_equal false, result
    end
    assert_includes item.errors[:base], "Cannot remove items from an order with established financial terms"

    # 5. Cannot add line item to zero-total order once terms are established
    order.reload
    assert_raises(ActiveRecord::RecordInvalid) do
      order.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Unauthorized Addon",
        price: 25.0,
        quantity: 1
      )
    end
    assert_equal 1, order.order_items.count

    # 6. Cascading parent order deletion cleanly destroys items
    order_id = order.id
    item_id = item.id
    assert_difference "Order.count", -1 do
      assert_difference "OrderItem.count", -1 do
        order.destroy!
      end
    end
    assert_not Order.exists?(order_id)
    assert_not OrderItem.exists?(item_id)
  end

  test "legitimate zero-total checkout creation via 100% coupon is supported and establishes immutable terms" do
    coupon = Coupon.create!(
      org_id: @org.id,
      code: "100PERCENTFREE",
      discount_type: "percentage",
      discount_value: 100,
      min_subtotal: 0.0
    )

    # Calculate authoritative pricing with 100% discount and zero shipping
    pricing = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 1 }],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      shipping_fee: 0.0,
      shipping_details: { "rule_applied" => "promotional_free_shipping", "free_shipping" => true },
      coupon: coupon,
      user: @user,
      organization: @org
    )

    assert_equal 0.0, pricing[:total]
    assert_equal @variant.price.to_f, pricing[:discount]
    assert_equal 0.0, pricing[:shipping_fee]
    assert_equal 0.0, pricing[:tax]

    order = Order.new(
      organization: @org,
      user: @user,
      shipping_address: "{}",
      subtotal: pricing[:subtotal],
      discount: pricing[:discount],
      shipping_fee: pricing[:shipping_fee],
      tax: pricing[:tax],
      total: pricing[:total],
      pricing_details: pricing[:pricing_details],
      coupon: coupon,
      coupon_code: coupon.code
    )
    order.order_items.build(
      product: @variant.product,
      product_variant: @variant,
      product_name: @variant.product.name,
      price: @variant.price,
      quantity: 1
    )

    assert order.save!
    assert order.persisted?
    assert_equal 0.0, order.total.to_f
    assert order.checkout_terms_established?
    assert order.financial_locked?

    # Recalculate totals refuses to modify established zero-total terms
    assert_equal false, order.recalculate_totals
    assert_equal 0.0, order.reload.total.to_f

    # Payment / confirmation transition succeeds
    assert order.update(status: "confirmed", payment_status: "paid")
    assert_equal "confirmed", order.reload.status
    assert_equal "paid", order.payment_status
    assert_equal 0.0, order.total.to_f
  end

  test "persisted confirmed, paid, or delivered order with empty pricing_details rejects line-item additions" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: {}
    )

    assert order.financial_locked?, "Confirmed/paid order must be financial_locked even with empty pricing_details"
    assert_not order.checkout_terms_established?, "Pricing details must be empty"

    assert_raises(ActiveRecord::RecordInvalid) do
      order.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Illegal Added Item",
        price: 50.0,
        quantity: 1
      )
    end
    assert_equal 0, order.order_items.count

    delivered_order = Order.create!(
      user: @user,
      organization: @org,
      status: "delivered",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      total: 100.0,
      pricing_details: {}
    )

    assert delivered_order.financial_locked?
    assert_not delivered_order.checkout_terms_established?

    assert_raises(ActiveRecord::RecordInvalid) do
      delivered_order.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Illegal Delivered Item",
        price: 25.0,
        quantity: 1
      )
    end
    assert_equal 0, delivered_order.order_items.count
  end

  test "persisted lifecycle-locked order with empty pricing_details does not have its financial totals recalculated" do
    order = Order.create!(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: "{}",
      subtotal: 100.0,
      discount: 0.0,
      shipping_fee: 50.0,
      tax: 18.0,
      total: 168.0,
      pricing_details: {}
    )

    # Direct call to recalculate_totals must return false and not mutate totals
    assert_equal false, order.recalculate_totals
    assert_equal 168.0, order.reload.total.to_f
    assert_equal 100.0, order.subtotal.to_f

    # Forcibly saved item bypassing validation must not trigger total recalculation in callbacks
    item = OrderItem.new(
      order: order,
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: "Bypassed Item",
      price: 999.0,
      quantity: 1
    )
    item.save(validate: false)

    # Order totals must remain completely intact despite item save callback
    order.reload
    assert_equal 168.0, order.total.to_f
    assert_equal 100.0, order.subtotal.to_f
  end

  test "unpriced pending draft retains its intended initial-pricing behavior on item addition" do
    draft = Order.create!(
      user: @user,
      organization: @org,
      status: "pending",
      payment_status: "unpaid",
      shipping_address: "{}"
    )

    assert_not draft.financial_locked?, "Pending draft without pricing must not be financially locked"
    assert_not draft.checkout_terms_established?, "Pending draft must not have checkout terms established"
    assert_equal 0.0, draft.total.to_f

    # Adding an item to an unpriced draft succeeds
    item = draft.order_items.create!(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: @product.name,
      price: 50.0,
      quantity: 2
    )

    assert item.persisted?
    draft.reload
    assert_equal 100.0, draft.subtotal.to_f
    assert_operator draft.total.to_f, :>, 0
    assert draft.checkout_terms_established?
    assert draft.financial_locked?
  end

  test "legitimate initial checkout creation succeeds for positive-total and zero-total orders" do
    # 1. Positive-total checkout creation with built items and authoritative pricing
    pricing_positive = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 2 }],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      user: @user,
      organization: @org
    )
    assert_operator pricing_positive[:total], :>, 0

    order_positive = Order.new(
      user: @user,
      organization: @org,
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" }.to_json,
      subtotal: pricing_positive[:subtotal],
      discount: pricing_positive[:discount],
      shipping_fee: pricing_positive[:shipping_fee],
      tax: pricing_positive[:tax],
      total: pricing_positive[:total],
      pricing_details: pricing_positive[:pricing_details]
    )
    order_positive.order_items.build(
      product: @variant.product,
      product_variant: @variant,
      product_name: @variant.product.name,
      price: @variant.price,
      quantity: 2
    )
    assert order_positive.save!
    assert order_positive.persisted?
    assert_equal pricing_positive[:total], order_positive.total.to_f
    assert order_positive.financial_locked?
    assert order_positive.checkout_terms_established?

    # Subsequent line item additions to this locked order must be rejected
    assert_raises(ActiveRecord::RecordInvalid) do
      order_positive.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Tampering Addon",
        price: 10.0,
        quantity: 1
      )
    end

    # 2. Zero-total checkout creation via 100% discount coupon
    zero_coupon = Coupon.create!(
      org_id: @org.id,
      code: "FREEZEROTEST",
      discount_type: "percentage",
      discount_value: 100,
      min_subtotal: 0.0
    )
    pricing_zero = PricingService.calculate(
      items: [{ product_variant_id: @variant.id, quantity: 1 }],
      shipping_address: { "state" => "Karnataka", "city" => "Bengaluru", "zip_code" => "560001" },
      shipping_fee: 0.0,
      shipping_details: { "rule_applied" => "promotional_free_shipping", "free_shipping" => true },
      coupon: zero_coupon,
      user: @user,
      organization: @org
    )
    assert_equal 0.0, pricing_zero[:total]

    order_zero = Order.new(
      user: @user,
      organization: @org,
      shipping_address: "{}",
      subtotal: pricing_zero[:subtotal],
      discount: pricing_zero[:discount],
      shipping_fee: pricing_zero[:shipping_fee],
      tax: pricing_zero[:tax],
      total: pricing_zero[:total],
      pricing_details: pricing_zero[:pricing_details],
      coupon: zero_coupon,
      coupon_code: zero_coupon.code
    )
    order_zero.order_items.build(
      product: @variant.product,
      product_variant: @variant,
      product_name: @variant.product.name,
      price: @variant.price,
      quantity: 1
    )
    assert order_zero.save!
    assert order_zero.persisted?
    assert_equal 0.0, order_zero.total.to_f
    assert order_zero.financial_locked?
    assert order_zero.checkout_terms_established?

    # Zero-total order cannot have line items added post-checkout
    assert_raises(ActiveRecord::RecordInvalid) do
      order_zero.order_items.create!(
        product_id: @product.id,
        product_variant_id: @variant.id,
        product_name: "Unauthorized Free Addon",
        price: 15.0,
        quantity: 1
      )
    end
  end

  test "the return window promised when the order was placed holds when the store changes its setting" do
    @org.update!(business_settings: (@org.business_settings || {}).merge("return_window_days" => 7))
    order = Order.create!(user: @user, organization: @org, shipping_address: "{}")
    order.update_columns(status: "delivered", delivered_at: 5.days.ago)

    @org.update!(business_settings: @org.business_settings.merge("return_window_days" => 3))
    order = Order.find(order.id)
    assert order.can_return?, "lowering the store's window doesn't take back the 7 days promised"
    assert_equal (order.delivered_at + 7.days).to_i, order.return_deadline.to_i

    @org.update!(business_settings: @org.business_settings.merge("return_window_days" => 30))
    order.update_columns(delivered_at: 10.days.ago)
    assert_not Order.find(order.id).can_return?, "raising it doesn't reopen returns on an older order"
  end
end
