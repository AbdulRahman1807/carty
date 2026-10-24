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
    cart_json = JSON.parse(response.body)["data"]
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
    cart_json2 = JSON.parse(response.body)["data"]
    assert_equal 1, cart_json2["items"].size, "Must not create duplicate line item"
    assert_equal 3, cart_json2["items"].first["quantity"], "Quantity must be incremented"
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
      cart_json = JSON.parse(response.body)["data"]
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
    json = JSON.parse(response.body)
    assert_equal "Only 5 items available", json["error"]
  end
end
