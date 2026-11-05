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

  test "POST /api/v1/cart/merge requires authentication" do
    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_unauth_test",
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }]
         },
         as: :json

    assert_response :unauthorized
  end

  test "POST /api/v1/cart/merge merges items and returns valid cart response" do
    @user.cart&.cart_items&.destroy_all

    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_ctrl_success",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }
           ]
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data = JSON.parse(response.body)["data"]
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
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
           ]
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data1 = JSON.parse(response.body)["data"]
    assert_equal false, data1["is_reused"]
    assert_equal 1, data1["cart"]["items"].first["quantity"]

    # Replay identical migration
    post "/api/v1/cart/merge",
         params: {
           migration_id: mig_id,
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
           ]
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data2 = JSON.parse(response.body)["data"]
    assert_equal true, data2["is_reused"], "Replayed request must have is_reused true"
    assert_equal 1, data2["cart"]["items"].first["quantity"], "Quantity must not be incremented on replay"
  end

  test "POST /api/v1/cart/merge accepts migration_id via X-Cart-Migration-Id header" do
    @user.cart&.cart_items&.destroy_all
    mig_id = "mig_header_#{SecureRandom.hex(4)}"

    post "/api/v1/cart/merge",
         params: {
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
           ]
         },
         headers: @auth_headers.merge("X-Cart-Migration-Id" => mig_id),
         as: :json

    assert_response :success
    data = JSON.parse(response.body)["data"]
    assert_equal mig_id, data["migration_id"]
  end

  test "POST /api/v1/cart/merge handles partial stock availability gracefully" do
    @user.cart&.cart_items&.destroy_all
    @variant.update_columns(stock: 2)

    post "/api/v1/cart/merge",
         params: {
           migration_id: "mig_ctrl_stock_adjust",
           items: [
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 5 }
           ]
         },
         headers: @auth_headers,
         as: :json

    assert_response :success
    data = JSON.parse(response.body)["data"]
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
             { product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }
           ]
         },
         headers: @auth_headers,
         as: :json

    assert_response :forbidden
    assert_equal "Migration ID mismatch", JSON.parse(response.body)["error"]
  end

  test "find_or_create_cart recovers from RecordNotUnique race condition and returns canonical cart" do
    @user.cart&.destroy
    @user.association(:cart).reset

    canonical_cart = Cart.create!(user: @user, organization: @org)

    get "/api/v1/cart", headers: @auth_headers, as: :json
    assert_response :success

    data = JSON.parse(response.body)["data"]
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
      data = JSON.parse(response.body)["data"]
      assert_not_nil data["id"]
      assert_equal 1, Cart.where(user_id: @user.id, org_id: @org.id).count, "Must result in exactly one cart in DB"
    ensure
      User.define_method(:create_cart!, orig_create)
    end
  end
end
