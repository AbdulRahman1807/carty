# frozen_string_literal: true

require "test_helper"

# Every path that changes stock for several variants locks their rows up front in ascending id
# order, as checkout does (OrderPlacement#reserve_items!). A path that locks them one at a time in
# the order's line order can hold one row while checkout holds the other: a deadlock.
class StockLockOrderTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @staff = users(:staff)
    @store.update!(business_settings: @store.business_settings.merge("cod_enabled" => true, "cod_max_order_value" => nil))
    @product = products(:tshirt)
    @low = product_variants(:tshirt_medium)
    @high = @product.variants.create!(name: "Large", sku: "TEE-L-LOCK", price: @low.price, stock: 20)
    assert_operator @low.id, :<, @high.id
  end

  # Lists the lines higher id first, so line order and id order differ.
  def place_order!
    address = { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210", address: "12 MG Road",
                city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
    items = [@high, @low].map { |variant| { product_id: @product.id, product_variant_id: variant.id, quantity: 2 } }
    post api_v1_orders_url, params: { order: { shipping_address: address, payment_method: "cash_on_delivery" }, items: items },
                            headers: auth_headers_for(@customer), as: :json
    assert_response :created
    Order.find(response.parsed_body.dig("data", "id"))
  end

  # The ids of product_variants rows locked FOR UPDATE, in the order the locks were taken.
  # Statements run in sequence; one statement locking several rows locks them in its ORDER BY
  # order (Postgres locks after sorting), not in the order its IN list names them, which follows
  # whatever order the caller's ids came in.
  def variant_lock_order(&)
    locked = []
    callback = lambda do |*, payload|
      sql = payload[:sql]
      next unless sql.include?(%("product_variants")) && sql.include?("FOR UPDATE")

      ids = Array(payload[:type_casted_binds]).flatten.grep(Integer).select { |id| [@low.id, @high.id].include?(id) }
      if ids.size > 1
        assert_match(/ORDER BY "product_variants"."id" ASC FOR UPDATE/, sql, "several variants locked without ordering by id")
        ids = ids.sort
      end
      locked.concat(ids)
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &)
    locked.uniq
  end

  test "releasing an order's stock locks its variants in id order, and restores each" do
    order = place_order!
    before = [@low, @high].map { |v| v.reload.stock }

    assert_equal([@low.id, @high.id], variant_lock_order { order.release_inventory! })
    assert_equal(before.map { |stock| stock + 2 }, [@low, @high].map { |v| v.reload.stock })
  end

  test "restocking a return locks its variants in id order, and restores each" do
    order = place_order!
    OrderFulfillmentService.ship!(order, carrier_name: "Delhivery", tracking_number: "1234567890123", actor: @staff)
    OrderFulfillmentService.deliver!(order.reload, actor: @staff)
    order_return = OrderReturnService.request_return!(order: order.reload, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @staff)
    before = [@low, @high].map { |v| v.reload.stock }

    locks = variant_lock_order do
      OrderReturnService.receive_and_complete!(order_return: order_return.reload, admin: @staff, restock: true,
                                               refund_method: "upi", refund_reference: "UPI-4471829")
    end

    assert_equal [@low.id, @high.id], locks
    assert_equal(before.map { |stock| stock + 2 }, [@low, @high].map { |v| v.reload.stock })
  end

  test "a reorder locks the variants in id order, as checkout does" do
    order = place_order!
    cart = @customer.cart || @customer.create_cart!(organization: @store)

    locks = variant_lock_order { ReorderService.call(cart: cart, order: order) }

    assert_equal [@low.id, @high.id], locks
  end

  test "restocking a partial return puts back only the units returned" do
    order = place_order!
    OrderFulfillmentService.ship!(order, carrier_name: "Delhivery", tracking_number: "1234567890123", actor: @staff)
    OrderFulfillmentService.deliver!(order.reload, actor: @staff)
    line = order.order_items.find_by!(product_variant_id: @high.id)
    order_return = OrderReturnService.request_return!(order: order.reload, user: @customer, reason: "Too small",
                                                      items_payload: [{ order_item_id: line.id, quantity: 1 }])
    OrderReturnService.approve!(order_return: order_return, admin: @staff)
    before = [@low, @high].map { |v| v.reload.stock }

    OrderReturnService.receive_and_complete!(order_return: order_return.reload, admin: @staff, restock: true,
                                             refund_method: "upi", refund_reference: "UPI-4471830")

    assert_equal([before[0], before[1] + 1], [@low, @high].map { |v| v.reload.stock })
  end
end
