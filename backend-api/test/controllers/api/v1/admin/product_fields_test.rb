# frozen_string_literal: true

require "test_helper"

# The store team's product fields: Admin › Product fields and the category editor.
class Api::V1::Admin::ProductFieldsTest < ActionDispatch::IntegrationTest
  setup do
    @staff = users(:staff)
    @org = organizations(:default)
    @clothing = categories(:clothing)
    @knives = Category.create!(org_id: @org.id, name: "Knives")
    @other = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
    @their_category = Category.create!(org_id: @other.id, name: "Theirs")
    @their_field = ProductField.create!(organization: @other, label: "Theirs", kind: "text")
  end

  def call(verb, path, params = nil, user: @staff)
    send(verb, "/api/v1/admin/#{path}", params: params, headers: auth_headers_for(user), as: :json)
  end

  def create_field(**attributes)
    call(:post, "product_fields", { product_field: { kind: "text" }.merge(attributes) })
  end

  def listed
    call(:get, "product_fields")
    response.parsed_body["data"]
  end

  test "the team creates, changes, orders and deletes fields, and each is recorded" do
    create_field(label: "Blade steel", kind: "pick_list", choices: ["VG-10", "440C"], filterable: true, category_ids: [@knives.id])
    assert_response :created
    steel = response.parsed_body["data"]
    assert_equal ["blade-steel", "Blade steel", "pick_list", ["VG-10", "440C"], true, [@knives.id], 0],
                 steel.values_at("key", "label", "kind", "choices", "filterable", "category_ids", "products_count")

    create_field(label: "Warranty", all_products: true)
    warranty = response.parsed_body["data"]

    call(:put, "product_fields/reorder", { ids: [warranty["id"], steel["id"]] })
    assert_response :success
    assert_equal ["Warranty", "Blade steel"], listed.pluck("label")

    ProductAttribute.create!(product: products(:tshirt), key: "Blade steel", value: "VG-10", product_field_id: steel["id"])
    assert_equal 1, listed.find { |f| f["id"] == steel["id"] }["products_count"]

    call(:patch, "product_fields/#{steel['id']}", { product_field: { label: "Steel", category_ids: [] } })
    assert_response :success
    assert_equal ["Steel", []], response.parsed_body["data"].values_at("label", "category_ids")

    call(:delete, "product_fields/#{steel['id']}")
    assert_response :success
    assert_equal ["Warranty"], listed.pluck("label")

    actions = ActivityEvent.where(org_id: @org.id).order(:id).pluck(:action).grep(/product_field/)
    assert_equal %w[product_field.created product_field.created product_fields.reordered product_field.updated product_field.deleted], actions
  end

  test "the activity log names the field that changed" do
    create_field(label: "Warranty")

    assert_equal "Warranty", ActivityEvent.where(action: "product_field.created").sole.subject_label
  end

  test "a change that isn't valid saves nothing, its categories included" do
    create_field(label: "Size", kind: "pick_list", choices: [], category_ids: [@knives.id])

    assert_response :unprocessable_entity
    assert_empty ProductField.where(org_id: @org.id)
    assert_empty CategoryProductField.all
  end

  test "another store's categories and fields are refused" do
    create_field(label: "Size", category_ids: [@their_category.id])
    assert_response :unprocessable_entity
    assert_includes response.body, "Choose categories from your store"
    assert_empty ProductField.where(org_id: @org.id)

    call(:patch, "product_fields/#{@their_field.id}", { product_field: { label: "Mine" } })
    assert_response :not_found
    call(:delete, "product_fields/#{@their_field.id}")
    assert_response :not_found
    call(:put, "product_fields/reorder", { ids: [@their_field.id] })
    assert_response :unprocessable_entity
    call(:get, "categories/#{@their_category.id}/product_fields")
    assert_response :not_found
    assert_equal "Theirs", @their_field.reload.label
  end

  test "a category's fields are listed with the ones it inherits, and ordered as a whole" do
    shirts = Category.create!(org_id: @org.id, name: "Shirts", parent: @clothing)
    create_field(label: "Brand", all_products: true)
    create_field(label: "Care", category_ids: [@clothing.id])
    create_field(label: "Fit", category_ids: [shirts.id])
    create_field(label: "Collar", category_ids: [shirts.id])
    ids = ProductField.where(org_id: @org.id).pluck(:label, :id).to_h

    call(:get, "categories/#{shirts.id}/product_fields")
    assert_response :success
    assert_equal ["Fit", "Collar"], response.parsed_body.dig("data", "assigned").pluck("label")
    assert_equal ["Brand", "Care"], response.parsed_body.dig("data", "inherited").pluck("label")

    call(:put, "categories/#{shirts.id}/product_fields", { ids: [ids["Collar"], ids["Fit"]] })
    assert_response :success
    assert_equal ["Collar", "Fit"], response.parsed_body.dig("data", "assigned").pluck("label")

    [[ids["Collar"]], [ids["Collar"], ids["Fit"], ids["Care"]], [ids["Collar"], ids["Collar"]]].each do |wrong|
      call(:put, "categories/#{shirts.id}/product_fields", { ids: wrong })
      assert_response :unprocessable_entity
    end
    assert_equal [ids["Collar"], ids["Fit"]], shirts.reload.category_product_fields.map(&:product_field_id)

    create_field(label: "Cuff", category_ids: [shirts.id])
    call(:get, "categories/#{shirts.id}/product_fields")
    assert_equal ["Collar", "Fit", "Cuff"], response.parsed_body.dig("data", "assigned").pluck("label"), "a new field goes last"
  end

  test "customers and visitors are refused" do
    call(:get, "product_fields", user: users(:customer))
    assert_response :forbidden
    create_field_as = -> { post "/api/v1/admin/product_fields", params: { product_field: { label: "X", kind: "text" } }, as: :json }
    create_field_as.call
    assert_response :unauthorized
    assert_empty ProductField.where(org_id: @org.id)
  end

  test "the product form gets a category's fields in the order the product page shows them" do
    shirts = Category.create!(org_id: @org.id, name: "Shirts", parent: @clothing)
    own = ProductField.create!(organization: @org, label: "Sleeve", kind: "text")
    parents = ProductField.create!(organization: @org, label: "Material", kind: "pick_list", choices: %w[Cotton])
    everywhere = ProductField.create!(organization: @org, label: "Brand", kind: "text", all_products: true)
    own.assign_categories!([shirts.id])
    parents.assign_categories!([@clothing.id])

    call(:get, "product_fields/applicable?category_id=#{shirts.id}")
    assert_response :success
    assert_equal [everywhere.label, "Material", "Sleeve"], response.parsed_body["data"].pluck("label")
    assert_equal %w[Cotton], response.parsed_body["data"].second["choices"]

    call(:get, "product_fields/applicable")
    assert_equal ["Brand"], response.parsed_body["data"].pluck("label")

    call(:get, "product_fields/applicable?category_id=#{@their_category.id}")
    assert_response :not_found
  end

  test "a change of kind that some values don't fit says which could become choices" do
    material = ProductField.create!(organization: @org, label: "Material", kind: "text")
    ProductAttribute.create!(product: products(:tshirt), value: "Silk", product_field: material)

    call(:patch, "product_fields/#{material.id}", { product_field: { kind: "pick_list", choices: ["Cotton"] } })
    assert_response :unprocessable_entity
    assert_equal ["Silk"], response.parsed_body.dig("data", "missing_choices")
    assert_includes response.parsed_body["error"], "Silk"

    call(:patch, "product_fields/#{material.id}", { product_field: { kind: "pick_list", choices: ["Cotton"], add_values_as_choices: true } })
    assert_response :success
    assert_equal %w[Cotton Silk], response.parsed_body.dig("data", "choices")
  end

  test "staff turn specifications into a field after seeing what would link, and it is recorded" do
    ProductAttribute.delete_all
    ProductAttribute.create!(product: products(:tshirt), key: "warranty", value: "1 year")

    call(:get, "product_fields/other_specs")
    assert_equal [{ "name" => "warranty", "products_count" => 1, "field_id" => nil }], response.parsed_body["data"]

    body = { name: "warranty", product_field: { kind: "text", category_ids: [@clothing.id] } }
    call(:post, "product_fields/from_spec", body.merge(preview: true))
    assert_response :success
    assert_equal 1, response.parsed_body.dig("data", "linked_count")
    assert_empty ProductField.where(org_id: @org.id)

    call(:post, "product_fields/from_spec", body)
    assert_response :success
    made = ProductField.where(org_id: @org.id).sole
    assert_equal ["warranty", [@clothing.id]], [made.label, made.categories.ids]
    assert_equal made.id, products(:tshirt).product_attributes.reload.sole.product_field_id
    assert_equal "product_field.specifications_linked", ActivityEvent.order(:id).last.action
  end

  test "making a field from another store's category or a name nothing uses is refused" do
    ProductAttribute.create!(product: products(:tshirt), key: "Warranty", value: "1 year")

    [true, false].each do |preview|
      call(:post, "product_fields/from_spec", { name: "Warranty", preview: preview, product_field: { kind: "text", category_ids: [@their_category.id] } })
      assert_response :unprocessable_entity
      assert_equal "Choose categories from your store", response.parsed_body["error"]
    end

    call(:post, "product_fields/from_spec", { name: "Nothing", product_field: { kind: "text" } })
    assert_response :not_found
    assert_empty ProductField.where(org_id: @org.id)
  end
end
