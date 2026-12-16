# test/controllers/api/v1/carts_controller_test.rb
# frozen_string_literal: true

require "test_helper"

class Api::V1::CartsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @auth_headers = auth_headers_for(@user)
  end

  test "POST /api/v1/cart/add adds item and subsequent add of same variant increments quantity (DATA-03)" do
    # 1. Add 1 item
    post "/api/v1/cart/add",
         params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
         headers: @auth_headers,
         as: :json

    assert_response :success
    cart_json = response.parsed_body["data"]
    assert_equal 1, cart_json["items"].size
    assert_equal 1, cart_json["items"].first["quantity"]

    cart = Cart.find(cart_json["id"])
    assert_equal 1, cart.cart_items.count

    # 2. Add 2 more of the same variant
    post "/api/v1/cart/add",
         params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
         headers: @auth_headers,
         as: :json

    assert_response :success
    cart_json_2 = response.parsed_body["data"]
    assert_equal 1, cart_json_2["items"].size, "Must not create duplicate line item"
    assert_equal 3, cart_json_2["items"].first["quantity"], "Quantity must be incremented"
    assert_equal 1, cart.cart_items.reload.count, "Must still be exactly 1 row in database"
  end

  test "POST /api/v1/cart/add gracefully handles RecordNotUnique race condition (DATA-03)" do
    # Seed one item
    post "/api/v1/cart/add",
         params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
         headers: @auth_headers,
         as: :json
    assert_response :success

    # Simulate concurrency race: CartItem#save! raises ActiveRecord::RecordNotUnique once on first attempt
    call_count = 0
    orig_save = CartItem.instance_method(:save!)

    CartItem.define_method(:save!) do |*args|
      call_count += 1
      if call_count == 1
        raise ActiveRecord::RecordNotUnique, "PG::UniqueViolation: duplicate key value violates unique constraint"
      else
        orig_save.bind_call(self, *args)
      end
    end

    begin
      post "/api/v1/cart/add",
           params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           headers: @auth_headers,
           as: :json

      assert_response :success
      cart_json = response.parsed_body["data"]
      assert_equal 1, cart_json["items"].size
      assert_equal 2, cart_json["items"].first["quantity"]
    ensure
      CartItem.define_method(:save!, orig_save)
    end
  end

  test "POST /api/v1/cart/add rejects quantity exceeding available variant stock" do
    @variant.update_columns(stock: 5)

    post "/api/v1/cart/add",
         params: { product_id: @product.id, product_variant_id: @variant.id, quantity: 10 },
         headers: @auth_headers,
         as: :json

    assert_response :unprocessable_entity
    json = response.parsed_body
    assert_equal "Only 5 items available", json["error"]
  end

  test "POST /api/v1/cart/merge requires authentication" do
    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_unauth_test",
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
         },
         as: :json

    assert_response :unauthorized
  end

  test "POST /api/v1/cart/merge refuses items that aren't a list of lines, and accepts an empty list" do
    [["bad"], "bad", Array.new(Order::MAX_LINES + 1) { { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 } }].each_with_index do |items, i|
      post "/api/v1/cart/merge", params: { migration_id: "mig_bad_items_#{i}", items: items }, headers: @auth_headers, as: :json
      assert_response :unprocessable_entity, items.inspect.first(40)
    end

    post "/api/v1/cart/merge", params: { migration_id: "mig_no_items", items: [] }, headers: @auth_headers, as: :json
    assert_response :success
  end

  test "POST /api/v1/cart/merge merges items and returns valid cart response" do
    @user.cart&.cart_items&.destroy_all

    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_ctrl_success",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 },
           ],
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data = response.parsed_body["data"]
    assert_equal "mig_ctrl_success", data["migration_id"]
    assert_equal false, data["is_reused"]
    assert_equal 1, data["merged_items"].size
    assert_equal 0, data["rejected_items"].size

    cart = data["cart"]
    assert_equal 1, cart["items"].size
    assert_equal @product.id, cart["items"].first["product_id"]
    assert_equal @variant.id, cart["items"].first["product_variant_id"]
    assert_equal 2, cart["items"].first["quantity"]
  end

  test "POST /api/v1/cart/merge is idempotent across consecutive calls" do
    @user.cart&.cart_items&.destroy_all
    mig_id = "mig_ctrl_idempotent_#{SecureRandom.hex(4)}"

    post "/api/v1/cart/merge",
         params: {
           migration_id: mig_id,
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data_1 = response.parsed_body["data"]
    assert_equal false, data_1["is_reused"]
    assert_equal 1, data_1["cart"]["items"].first["quantity"]

    # Replay identical migration
    post "/api/v1/cart/merge",
         params: {
           migration_id: mig_id,
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data_2 = response.parsed_body["data"]
    assert_equal true, data_2["is_reused"], "Replayed request must have is_reused true"
    assert_equal 1, data_2["cart"]["items"].first["quantity"], "Quantity must not be incremented on replay"
  end

  test "POST /api/v1/cart/merge accepts migration_id via X-Cart-Migration-Id header" do
    @user.cart&.cart_items&.destroy_all
    mig_id = "mig_header_#{SecureRandom.hex(4)}"

    post "/api/v1/cart/merge",
         params: {
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: @auth_headers.merge("X-Cart-Migration-Id" => mig_id),
         as: :json

    assert_response :success
    data = response.parsed_body["data"]
    assert_equal mig_id, data["migration_id"]
  end

  test "POST /api/v1/cart/merge handles partial stock availability gracefully" do
    @user.cart&.cart_items&.destroy_all
    @variant.update_columns(stock: 2)

    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_ctrl_stock_adjust",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 5 },
           ],
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data = response.parsed_body["data"]
    assert_equal 1, data["merged_items"].size
    assert_equal 2, data["merged_items"].first["quantity_added"]
    assert_equal 1, data["rejected_items"].size
    assert_equal 2, data["cart"]["items"].first["quantity"]
  end

  test "POST /api/v1/cart/merge rejects migration_id that belongs to another user" do
    other_user = users(:admin)
    other_cart = other_user.cart || other_user.create_cart!(organization: @org)
    mig_id = "mig_stolen_#{SecureRandom.hex(4)}"

    CartMigration.create!(
      cart: other_cart,
      user: other_user,
      organization: @org,
      migration_id: mig_id,
      status: "completed",
      source_items: [],
      merged_items: [],
      rejected_items: []
    )

    post "/api/v1/cart/merge",
         params: {
           migration_id: mig_id,
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 },
           ],
         },
         headers: @auth_headers,
         as: :json

    assert_response :forbidden
    assert_equal "Migration ID mismatch", response.parsed_body["error"]
  end

  test "find_or_create_cart recovers from RecordNotUnique race condition and returns canonical cart" do
    @user.cart&.destroy
    @user.association(:cart).reset

    canonical_cart = Cart.create!(user: @user, organization: @org)

    get "/api/v1/cart", headers: @auth_headers, as: :json
    assert_response :success

    data = response.parsed_body["data"]
    assert_equal canonical_cart.id, data["id"], "Must return existing canonical cart created concurrently"
  end

  test "find_or_create_cart handles simulated concurrent ActiveRecord::RecordNotUnique cleanly" do
    @user.cart&.destroy
    @user.association(:cart).reset

    orig_create = User.instance_method(:create_cart!)
    call_count = 0

    User.define_method(:create_cart!) do |*args, **kwargs|
      call_count += 1
      if call_count == 1
        Cart.create!(user: self, organization: self.organization)
        raise ActiveRecord::RecordNotUnique, "PG::UniqueViolation: duplicate key value violates unique constraint"
      else
        orig_create.bind_call(self, *args, **kwargs)
      end
    end

    begin
      get "/api/v1/cart", headers: @auth_headers, as: :json
      assert_response :success
      data = response.parsed_body["data"]
      assert_not_nil data["id"]
      assert_equal 1, Cart.where(user_id: @user.id, org_id: @org.id).count, "Must result in exactly one cart in DB"
    ensure
      User.define_method(:create_cart!, orig_create)
    end
  end

  # --- Buy again -----------------------------------------------------------------------------------

  def delivered_order_with(user, *lines)
    order = Order.new(org_id: @org.id, user: user, shipping_address: "{}", status: "delivered", payment_status: "paid")
    lines.each { |product, variant, quantity| order.order_items.build(product: product, product_variant: variant, price: variant.price, quantity: quantity, total: variant.price * quantity) }
    order.save!
    order
  end

  test "POST /api/v1/cart/reorder puts back what can be bought and names what can't" do
    gone = Product.new(name: "Retired jacket", status: "active", org_id: @org.id, category: categories(:clothing))
    gone.variants.build(name: "Retired L", sku: "RE-L", price: 10, stock: 3)
    gone.save!
    gone.update_columns(status: "archived")
    off = @product.variants.create!(name: "Switched off", sku: "TEE-OFF", price: 29.99, stock: 5, is_active: false)
    scarce = @product.variants.create!(name: "Scarce", sku: "TEE-SC", price: 29.99, stock: 2)
    order = delivered_order_with(@user, [@product, @variant, 2], [@product, off, 1], [@product, scarce, 5], [gone, gone.variants.first, 1])

    post "/api/v1/cart/reorder", params: { order_id: order.id }, headers: @auth_headers, as: :json

    assert_response :success
    data = response.parsed_body["data"]
    assert_equal [["Medium", 2], ["Scarce", 2]], data["added"].map { |line| [line["variant_name"], line["quantity"]] }.sort
    reasons = data["skipped"].to_h { |line| [line["variant_name"] || line["product_name"], line["reason"]] }
    assert_equal "No longer sold", reasons["Switched off"]
    assert_equal "No longer sold", reasons["Retired L"]
    assert_equal "Only 2 of 5 are in stock", reasons["Scarce"]
    assert_equal({ @variant.id => 2, scarce.id => 2 }, Cart.find(data["cart"]["id"]).cart_items.to_h { |item| [item.product_variant_id, item.quantity] })
  end

  test "reorder adds to what is already in the cart, never beyond the stock, and only for your own orders" do
    scarce = @product.variants.create!(name: "Scarce", sku: "TEE-SC", price: 29.99, stock: 3)
    post "/api/v1/cart/add", params: { product_id: @product.id, product_variant_id: scarce.id, quantity: 2 }, headers: @auth_headers, as: :json
    order = delivered_order_with(@user, [@product, scarce, 2])

    post "/api/v1/cart/reorder", params: { order_id: order.id }, headers: @auth_headers, as: :json
    assert_response :success
    assert_equal 3, @user.cart.reload.cart_items.find_by(product_variant_id: scarce.id).quantity
    assert_equal ["Only 1 of 2 are in stock"], response.parsed_body.dig("data", "skipped").pluck("reason")

    other = User.create!(email_address: "someone@example.com", password: "password123", role: "customer", organization: @org)
    post "/api/v1/cart/reorder", params: { order_id: delivered_order_with(other, [@product, @variant, 1]).id }, headers: @auth_headers, as: :json
    assert_response :not_found

    post "/api/v1/cart/reorder", params: { order_id: order.id }, as: :json
    assert_response :unauthorized
  end

  # The cart page's calls: PUT /cart/update, DELETE /cart/remove and POST /cart/acknowledge_prices.
  def cart_item_for(user, quantity: 1)
    cart = user.cart || user.create_cart!(organization: @org)
    cart.cart_items.create!(product: @product, product_variant: @variant, quantity: quantity)
  end

  def other_customer
    User.create!(name: "Other", email_address: "other-#{SecureRandom.hex(4)}@example.com", password: "password123",
                 role: "customer", organization: @org)
  end

  test "changing a line's quantity keeps within the stock and needs at least one" do
    item = cart_item_for(@user)

    put "/api/v1/cart/update", params: { item_id: item.id, quantity: 4 }, headers: @auth_headers, as: :json
    assert_response :success
    assert_equal [4], response.parsed_body.dig("data", "items").pluck("quantity")

    [0, @variant.stock + 1].each do |quantity|
      put "/api/v1/cart/update", params: { item_id: item.id, quantity: quantity }, headers: @auth_headers, as: :json
      assert_response :unprocessable_entity
    end
    assert_equal 4, item.reload.quantity
  end

  test "a line is removed from your own cart" do
    item = cart_item_for(@user)

    delete "/api/v1/cart/remove?item_id=#{item.id}", headers: @auth_headers

    assert_response :success
    assert_empty response.parsed_body.dig("data", "items")
    assert_not CartItem.exists?(item.id)
  end

  test "another customer's cart line can't be changed or removed" do
    item = cart_item_for(@user, quantity: 2)
    headers = auth_headers_for(other_customer)

    put "/api/v1/cart/update", params: { item_id: item.id, quantity: 5 }, headers: headers, as: :json
    assert_response :not_found
    delete "/api/v1/cart/remove?item_id=#{item.id}", headers: headers
    assert_response :not_found

    assert_equal 2, item.reload.quantity
  end

  test "acknowledging price changes brings each line to the current price" do
    item = cart_item_for(@user, quantity: 2)
    item.update_columns(price: 19.99, total: 39.98)

    post "/api/v1/cart/acknowledge_prices", headers: @auth_headers, as: :json

    assert_response :success
    assert_equal [@variant.price, @variant.price * 2], item.reload.values_at(:price, :total)
  end
end
