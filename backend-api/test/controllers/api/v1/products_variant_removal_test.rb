# frozen_string_literal: true

require "test_helper"

# Removing variants in the product form, where removing an option value removes several at once.
class Api::V1::ProductsVariantRemovalTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:admin)
    @product = products(:tshirt)
    @ordered = @product.variants.create!(name: "Large", sku: "TEE-L", price: 10, stock: 1)
    order = Order.create!(user: users(:customer), organization: organizations(:default),
                          shipping_address: { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210",
                                              address: "12 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }.to_json)
    order.order_items.create!(product: @product, product_variant: @ordered, product_name: @product.name, price: 10, quantity: 1, total: 10)
  end

  def remove(format, rows)
    patch "/api/v1/products/#{@product.id}", params: { product: { name: "Renamed", variants_attributes: rows } },
                                             headers: auth_headers_for(@owner), as: format
  end

  test "a variant that has been ordered isn't removed, the reason is given and nothing else is saved" do
    name = @product.name

    { json: [{ id: @ordered.id, _destroy: true }], url_encoded_form: { "0" => { id: @ordered.id, _destroy: "true" } } }.each do |format, rows|
      remove(format, rows)

      assert_response :unprocessable_content
      assert_equal ["Large has been ordered, so it can't be removed. Set its stock to 0 to stop selling it."], response.parsed_body["error"]
      assert ProductVariant.exists?(@ordered.id)
      assert_equal name, @product.reload.name
    end
  end

  test "a variant nobody has ordered is removed" do
    extra = @product.variants.create!(name: "Small", sku: "TEE-S", price: 10, stock: 1)

    remove(:json, [{ id: extra.id, _destroy: true }, { id: @ordered.id, _destroy: false }])

    assert_response :success
    assert_not ProductVariant.exists?(extra.id)
  end
end
