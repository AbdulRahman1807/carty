# frozen_string_literal: true

require "test_helper"

# F47: an order can't include a product the shopper can't buy: a draft or archived product, a
# switched-off size, a size of a different product, or another store's product. Each is refused
# with its reason, and nothing is created or taken from stock. So is a total the shopper was shown
# that can't be read as an amount.
class OrderPlacementRefusalsTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:customer)
    @org = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @address = { full_name: "John Doe", email: "john@example.com", phone: "9876543210", address: "123 MG Road",
                 city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
  end

  def place(product_id, variant_id, expected_total: nil)
    post api_v1_orders_url, params: { items: [{ product_id: product_id, product_variant_id: variant_id, quantity: 1 }],
                                      order: { shipping_address: @address, expected_total: expected_total }.compact, },
                            headers: auth_headers_for(@user), as: :json
  end

  def assert_refused(message, product_id: @product.id, variant_id: @variant.id, expected_total: nil)
    stock = ProductVariant.pluck(:id, :stock).to_h
    assert_no_difference -> { Order.count } do
      place(product_id, variant_id, expected_total: expected_total)
    end
    assert_response :unprocessable_entity
    assert_equal message, response.parsed_body["error"]
    assert_equal stock, ProductVariant.pluck(:id, :stock).to_h
  end

  def other_product(organization: @org, name: "Other Shirt")
    category = organization == @org ? @product.category : Category.create!(name: "Other Cat", organization: organization)
    product = Product.new(name: name, organization: organization, category: category, status: "active")
    product.variants.build(name: "One", sku: "OTHER-#{SecureRandom.hex(4)}", price: 300, stock: 5, is_active: true)
    product.save!
    product
  end

  test "a draft product is refused" do
    @product.update_columns(status: "draft")
    assert_refused("#{@product.name} is no longer available for purchase")
  end

  test "an archived product is refused" do
    @product.update_columns(status: "archived")
    assert_refused("#{@product.name} is no longer available for purchase")
  end

  test "a switched-off size is refused" do
    @variant.update_columns(is_active: false)
    assert_refused("#{@variant.name} is no longer available for purchase")
  end

  test "a size of a different product is refused" do
    assert_refused("Variant not found", variant_id: other_product.variants.first.id)
  end

  test "another store's product is refused" do
    store = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(3)}", is_active: true, status: "published")
    foreign = other_product(organization: store, name: "Foreign Shirt")
    assert_refused("All items must belong to the same store", product_id: foreign.id, variant_id: foreign.variants.first.id)
  end

  test "a total that isn't an amount is refused, not a server error" do
    ["abc", "₹1,299", "NaN", "Infinity", "-Infinity"].each do |total|
      assert_refused("The total shown at checkout couldn't be read. Please review your order and try again.", expected_total: total)
    end
  end
end
