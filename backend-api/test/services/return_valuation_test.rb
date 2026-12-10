require "test_helper"

# What a return refunds: the returned units' share of what the customer actually paid, from the
# order's pricing snapshot (the coupon's share taken off, GST charged on top added back).
class ReturnValuationTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @category = categories(:clothing)
  end

  def product(price, gst_rate: BigDecimal("0.05"))
    record = Product.new(name: "Item #{SecureRandom.hex(3)}", status: "active", org_id: @store.id, category: @category, gst_rate: gst_rate)
    record.variants.build(name: "One", sku: "RV-#{SecureRandom.hex(4)}", price: price, stock: 20)
    record.save!
    record
  end

  # A delivered, paid order priced by the pricing engine. lines: [[product, quantity]].
  def delivered_order(lines, discount: 0)
    order = Order.new(organization: @store, user: @customer, status: "pending", payment_status: "unpaid", discount: discount,
                      shipping_address: { full_name: "Asha", address: "1 MG Road", city: "Pune", state: "Maharashtra", zip_code: "411001" }.to_json)
    lines.each do |item_product, quantity|
      variant = item_product.variants.first
      order.order_items.build(product: item_product, product_variant: variant, product_name: item_product.name,
                              price: variant.price, quantity: quantity, total: variant.price * quantity, gst_rate: item_product.gst_rate)
    end
    pricing = PricingService.calculate_order(order)
    order.assign_attributes(pricing.slice(:subtotal, :discount, :shipping_fee, :tax, :total, :pricing_details))
    order.save!
    order.update_columns(status: "delivered", payment_status: "paid", delivered_at: 1.day.ago)
    order.reload
  end

  def request_return(order, items)
    OrderReturnService.request_return!(order: order, user: @customer, reason: "Doesn't fit",
                                       items_payload: items.map { |item, qty| { order_item_id: item.id, quantity: qty } })
  end

  def complete(order_return)
    order_return.update_columns(status: "completed")
    order_return.order.update_columns(status: "delivered")
  end

  test "a partial return on a discounted order refunds the item's price after its share of the coupon" do
    first = product(1000)
    second = product(1000)
    order = delivered_order([[first, 1], [second, 1]], discount: 1000)
    assert_equal BigDecimal("1000"), order.discount
    paid = order.total

    ret = request_return(order, [[order.order_items.find_by(product: first), 1]])

    assert_equal BigDecimal("500"), ret.refund_amount, "half the order's value, after half the discount; not the whole payment"
    assert_operator ret.refund_amount, :<, paid
  end

  test "in a tax-exclusive store a partial return refunds the GST paid on top" do
    @store.update!(business_settings: @store.business_settings.merge("prices_include_tax" => false))
    item = product(1000, gst_rate: BigDecimal("0.18"))
    order = delivered_order([[item, 2]])
    line = order.order_items.first

    ret = request_return(order, [[line, 1]])

    assert_equal BigDecimal("1180"), ret.refund_amount
  end

  test "separate returns of a whole order refund exactly what was paid, shipping with the last" do
    first = product(333.33)
    second = product(250)
    order = delivered_order([[first, 3], [second, 1]], discount: 100)
    first_line = order.order_items.find_by(product: first)
    second_line = order.order_items.find_by(product: second)

    returns = []
    [[[first_line, 1]], [[first_line, 1]], [[second_line, 1]], [[first_line, 1]]].each do |items|
      returns << request_return(order.reload, items)
      complete(returns.last)
    end

    assert_equal order.total, returns.sum(&:refund_amount)
    assert_not ReturnValuation.new(order).value(returns.first.order_return_items.map { |ri| [ri.order_item, ri.quantity] }, {}).includes_shipping
  end

  test "an order priced before line snapshots existed is valued from its totals" do
    item = product(1000)
    order = delivered_order([[item, 2]], discount: 200)
    order.update_columns(pricing_details: {})

    ret = request_return(order, [[order.order_items.first, 1]])

    assert_equal ((order.total - order.shipping_fee) / 2).round(2), ret.refund_amount
  end
end
