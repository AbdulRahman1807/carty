require "test_helper"

class Api::V1::ProductVariantsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  def variant_url(variant = @variant, product: @product)
    api_v1_product_variant_url(product, variant)
  end

  def update_variant(attributes, user: users(:staff))
    patch variant_url, params: { variant: attributes }, headers: auth_headers_for(user), as: :json
  end

  def new_product(organization: @store, name: "Hoodie")
    category = Category.create!(name: "Tops #{SecureRandom.hex(3)}", organization: organization)
    Product.create!(name: name, organization: organization, category: category, status: "active",
                    variants_attributes: [{ name: "Small", sku: "SKU-#{SecureRandom.hex(4)}", price: 10, stock: 1 }])
  end

  def other_store_product
    other_store = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}", is_active: true)
    product = new_product(organization: other_store, name: "Other Tee")
    [product, product.variants.first]
  end

  test "a signed-in customer of the store lists a product's variants" do
    get api_v1_product_variants_url(@product), headers: auth_headers_for(users(:customer)), as: :json

    assert_response :success
    assert_equal ["TEE-M"], response.parsed_body["data"].pluck("sku")
  end

  test "a signed-in customer of the store sees a variant" do
    get variant_url, headers: auth_headers_for(users(:customer)), as: :json

    assert_response :success
    assert_equal ["TEE-M", "29.99", 50], response.parsed_body["data"].values_at("sku", "price", "stock")
  end

  test "a customer can't read the variants of a draft or archived product" do
    %w[draft archived].each do |status|
      @product.update_columns(status: status)

      get api_v1_product_variants_url(@product), headers: auth_headers_for(users(:customer)), as: :json
      assert_response :not_found, status
      get variant_url, headers: auth_headers_for(users(:customer)), as: :json
      assert_response :not_found, status
    end
  end

  test "a customer sees only a product's variants on sale, and the team sees them all" do
    hidden = @product.variants.create!(name: "Retired", sku: "TEE-OLD", price: 10, stock: 3, is_active: false)

    get api_v1_product_variants_url(@product), headers: auth_headers_for(users(:customer)), as: :json
    assert_equal ["TEE-M"], response.parsed_body["data"].pluck("sku")
    get variant_url(hidden), headers: auth_headers_for(users(:customer)), as: :json
    assert_response :not_found

    get api_v1_product_variants_url(@product), headers: auth_headers_for(users(:staff)), as: :json
    assert_equal ["TEE-M", "TEE-OLD"], response.parsed_body["data"].pluck("sku").sort
  end

  test "nobody signed in gets 401, for the list as well as one variant" do
    get variant_url, as: :json
    assert_response :unauthorized

    get api_v1_product_variants_url(@product), as: :json
    assert_response :unauthorized
  end

  test "a variant asked for under another product is not found" do
    other = new_product

    get variant_url(product: other), headers: auth_headers_for(users(:admin)), as: :json

    assert_response :not_found
  end

  test "another store's product and its variants are not found, even by a store owner" do
    product, variant = other_store_product

    get variant_url(variant, product: product), headers: auth_headers_for(users(:admin)), as: :json
    assert_response :not_found

    delete variant_url(variant, product: product), headers: auth_headers_for(users(:admin)), as: :json
    assert_response :not_found
    assert ProductVariant.exists?(variant.id)
  end

  test "staff change a variant's name, price, MRP and stock" do
    update_variant({ name: "Medium (new)", price: "24.50", mrp: "30", stock: 7 })

    assert_response :success
    @variant.reload
    assert_equal ["Medium (new)", BigDecimal("24.50"), BigDecimal("30"), 7], [@variant.name, @variant.price, @variant.mrp, @variant.stock]
    assert_equal "24.5", response.parsed_body.dig("data", "price").to_f.to_s
  end

  test "the SKU is not changed through this endpoint" do
    update_variant({ sku: "HACKED", stock: 9 })

    assert_response :success
    @variant.reload
    assert_equal ["TEE-M", 9], [@variant.sku, @variant.stock]
  end

  test "an invalid change is refused with the reasons and nothing is saved" do
    update_variant({ price: "40", mrp: "35", stock: -1 })

    assert_response :unprocessable_entity
    assert_match(/MRP/, response.body)
    assert_match(/stock/i, response.body)
    @variant.reload
    assert_equal [BigDecimal("29.99"), nil, 50], [@variant.price, @variant.mrp, @variant.stock]
  end

  test "customers can't add a variant" do
    post api_v1_product_variants_url(@product), params: { variant: { name: "Large", sku: "TEE-L", price: 1, stock: 1 } },
                                                headers: auth_headers_for(users(:customer)), as: :json

    assert_response :forbidden
    assert_equal ["TEE-M"], @product.variants.reload.pluck(:sku)
  end

  test "staff add a variant with its SKU" do
    post api_v1_product_variants_url(@product), params: { variant: { name: "Large", sku: "TEE-L", price: 31, stock: 5 } },
                                                headers: auth_headers_for(users(:staff)), as: :json

    assert_response :created
    variant = @product.variants.reload.find_by!(sku: "TEE-L")
    assert_equal ["Large", BigDecimal("31"), 5], [variant.name, variant.price, variant.stock]
  end

  test "a variant with a SKU already in use is refused" do
    assert_no_difference "ProductVariant.count" do
      post api_v1_product_variants_url(@product), params: { variant: { name: "Large", sku: "TEE-M", price: 31, stock: 5 } },
                                                  headers: auth_headers_for(users(:staff)), as: :json
    end

    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "Sku has already been taken"
  end

  test "customers can't change a variant's price or stock" do
    update_variant({ price: "0.01", stock: 0 }, user: users(:customer))

    assert_response :forbidden
    assert_equal [BigDecimal("29.99"), 50], [@variant.reload.price, @variant.stock]
  end

  test "customers can't delete a variant" do
    delete variant_url, headers: auth_headers_for(users(:customer)), as: :json

    assert_response :forbidden
    assert ProductVariant.exists?(@variant.id)
  end

  def add_second_variant(product = @product)
    product.variants.create!(name: "Large", sku: "TEE-L-#{SecureRandom.hex(3)}", price: 31, stock: 5)
  end

  test "the owner deletes a variant nobody has ordered, and it leaves the carts it was in" do
    add_second_variant
    cart = Cart.create!(user: users(:customer), organization: @store)
    cart.cart_items.create!(product: @product, product_variant: @variant, quantity: 1)

    delete variant_url, headers: auth_headers_for(users(:admin)), as: :json

    assert_response :success
    assert_not ProductVariant.exists?(@variant.id)
    assert_empty cart.cart_items.reload
  end

  test "a variant that has been ordered is not deleted" do
    add_second_variant
    order = Order.create!(user: users(:customer), organization: @store, shipping_address: { email: "a@example.com" }.to_json)
    item = OrderItem.create!(order: order, product: @product, product_variant: @variant, quantity: 1, price: 29.99)

    delete variant_url, headers: auth_headers_for(users(:admin)), as: :json

    assert_response :unprocessable_entity
    assert_match(/order items/i, response.parsed_body["error"].join)
    assert ProductVariant.exists?(@variant.id)
    assert_equal @variant.id, item.reload.product_variant_id
  end

  test "the only variant of a product on sale is not deleted" do
    delete variant_url, headers: auth_headers_for(users(:admin)), as: :json

    assert_response :unprocessable_entity
    assert_equal "Product must have at least one variant", response.parsed_body["error"]
    assert ProductVariant.exists?(@variant.id)
  end

  test "a draft product's only variant can be deleted" do
    @product.update!(status: "draft")

    delete variant_url, headers: auth_headers_for(users(:admin)), as: :json

    assert_response :success
    assert_not ProductVariant.exists?(@variant.id)
  end
end
