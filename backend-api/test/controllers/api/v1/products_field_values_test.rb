# frozen_string_literal: true

require "test_helper"

# Field values on the product API: what the admin form saves and the product page shows.
class Api::V1::ProductsFieldValuesTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:admin)
    @org = organizations(:default)
    @product = products(:tshirt)
    @material = ProductField.create!(organization: @org, label: "Material", kind: "pick_list", choices: %w[Cotton Linen])
    @height = ProductField.create!(organization: @org, label: "Heel height", kind: "number", unit: "cm")
    @brand = ProductField.create!(organization: @org, label: "Maker", kind: "text", all_products: true)
    @material.assign_categories!([@product.category_id])
    @height.assign_categories!([@product.category_id])
    @product.product_attributes.destroy_all
  end

  def save_specs(rows)
    patch "/api/v1/products/#{@product.id}", params: { product: { product_attributes_attributes: rows } },
                                             headers: auth_headers_for(@owner), as: :json
  end

  def shown
    get "/api/v1/products/#{@product.slug}"
    response.parsed_body.dig("data", "product_attributes")
  end

  test "a value is saved to its field, under the field's name" do
    save_specs([{ product_field_id: @material.id, value: "linen" }])

    assert_response :success
    row = @product.product_attributes.reload.sole
    assert_equal ["Material", "Linen", @material.id], [row.key, row.value, row.product_field_id]
    assert_equal @material.id, response.parsed_body.dig("data", "product_attributes", 0, "product_field_id")
  end

  test "a value that doesn't fit is refused and nothing is saved" do
    save_specs([{ product_field_id: @material.id, value: "Silk" }])

    assert_response :unprocessable_entity
    assert_equal ["Specification value for Material must be one of: Cotton, Linen"], response.parsed_body["error"]
    assert_empty @product.product_attributes.reload
  end

  test "saving a linked value without its name keeps it linked after the field is renamed" do
    save_specs([{ product_field_id: @material.id, value: "Cotton" }])
    row = @product.product_attributes.reload.sole
    @material.update!(label: "Fabric")

    save_specs([{ id: row.id, product_field_id: @material.id, value: "Linen" }])

    assert_response :success
    assert_equal ["Fabric", "Linen", @material.id], row.reload.values_at(:key, :value, :product_field_id)
  end

  test "another store's field can't be used" do
    other = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
    theirs = ProductField.create!(organization: other, label: "Theirs", kind: "text")

    save_specs([{ product_field_id: theirs.id, value: "x" }])

    assert_response :unprocessable_entity
    assert_empty @product.product_attributes.reload
  end

  test "the product page lists field values in field order with their unit, then the rest" do
    ProductAttribute.create!(product: @product, key: "Made in", value: "Sheffield")
    ProductAttribute.create!(product: @product, value: "7", product_field: @height)
    ProductAttribute.create!(product: @product, value: "Cotton", product_field: @material)
    ProductAttribute.create!(product: @product, value: "Acme", product_field: @brand)

    assert_equal [["Maker", "Acme", nil], ["Material", "Cotton", nil], ["Heel height", "7", "cm"], ["Made in", "Sheffield", nil]],
                 (shown.map { |row| row.values_at("key", "value", "unit") })
  end

  test "the order a product's specifications are stored in is left alone" do
    ProductAttribute.create!(product: @product, key: "Made in", value: "Sheffield")
    ProductAttribute.create!(product: @product, value: "Cotton", product_field: @material)
    shown

    assert_equal ["Made in", "Material"], @product.reload.product_attributes.map(&:key)
  end
end
