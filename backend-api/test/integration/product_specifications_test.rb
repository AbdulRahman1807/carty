# frozen_string_literal: true

require "test_helper"

# Specifications (product attributes): edited in the admin product form, shown on the product page.
class ProductSpecificationsTest < ActionDispatch::IntegrationTest
  setup do
    @tee = products(:tshirt)
  end

  def update(user, fields)
    put "/api/v1/products/#{@tee.id}", params: { product: fields }, headers: auth_headers_for(user)
  end

  test "owner and staff add, change and remove specifications through the product form" do
    update(users(:admin), product_attributes_attributes: { "0" => { key: " Material ", value: "Cotton" }, "1" => { key: "Fit", value: "Regular" } })
    assert_response :success
    assert_equal([%w[Material Cotton], %w[Fit Regular]], @tee.reload.product_attributes.map { |a| [a.key, a.value] })

    material, fit = @tee.product_attributes
    update(users(:staff), product_attributes_attributes: { "0" => { id: material.id, key: "Material", value: "Organic cotton" },
                                                           "1" => { id: fit.id, _destroy: "true" }, })
    assert_response :success
    assert_equal([["Material", "Organic cotton"]], @tee.reload.product_attributes.map { |a| [a.key, a.value] })

    get "/api/v1/products/#{@tee.id}"
    assert_equal([{ "key" => "Material", "value" => "Organic cotton" }], response.parsed_body.dig("data", "product_attributes").map { |a| a.slice("key", "value") })
  end

  test "a repeated name or too many specifications is refused with a message the form shows" do
    update(users(:admin), product_attributes_attributes: { "0" => { key: "Material", value: "Cotton" }, "1" => { key: "material", value: "Linen" } })
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"].to_s, "Specification Material is listed more than once."

    too_many = (1..31).to_h { |i| [i.to_s, { key: "Spec #{i}", value: "x" }] }
    update(users(:admin), product_attributes_attributes: too_many)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"].to_s, "at most 30 specifications"
    assert_empty @tee.reload.product_attributes
  end

  test "customers can't change specifications" do
    update(users(:customer), product_attributes_attributes: { "0" => { key: "Material", value: "Cotton" } })
    assert_response :forbidden
    assert_empty @tee.reload.product_attributes
  end

  test "a specification can't be moved from another product" do
    other = Product.create!(organization: @tee.organization, category: @tee.category, name: "Other", status: "active",
                            variants_attributes: [{ name: "One", sku: "OTHER-1", price: 10, stock: 1 }],
                            product_attributes_attributes: [{ key: "Material", value: "Wool" }])
    update(users(:admin), product_attributes_attributes: { "0" => { id: other.product_attributes.first.id, value: "Stolen" } })
    assert_response :not_found
    assert_equal "Wool", other.product_attributes.first.reload.value
  end
end
