# frozen_string_literal: true

require "test_helper"

# Drafts: a product saved part-way (name only), finished later, never shown to shoppers.
class ProductDraftsTest < ActionDispatch::IntegrationTest
  def create(fields, user: users(:admin))
    post "/api/v1/products", params: { product: fields }, headers: auth_headers_for(user)
  end

  test "a draft needs only a name; the category and variants can come later" do
    create({ name: "Half-done Hoodie", status: "draft", description: "Fleece" }, user: users(:staff))
    assert_response :created

    draft = Product.find(response.parsed_body.dig("data", "id"))
    assert_equal ["draft", nil, 0], [draft.status, draft.category_id, draft.variants.count]
  end

  test "what is filled in on a draft must still be valid" do
    create({ name: "Bad Draft", status: "draft", variants_attributes: { "0" => { name: "S", sku: "", price: "-1", stock: "1" } } })
    assert_response :unprocessable_entity
  end

  test "a draft can't go live until it is complete" do
    create({ name: "Almost There Tee", status: "draft" })
    id = response.parsed_body.dig("data", "id")

    put "/api/v1/products/#{id}", params: { product: { status: "active" } }, headers: auth_headers_for(users(:admin))
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "Category can't be blank"
    assert_includes response.parsed_body["error"], "Product must have at least one variant"

    put "/api/v1/products/#{id}", params: { product: { status: "active", category_id: categories(:clothing).id,
                                                       variants_attributes: { "0" => { name: "M", sku: "ATT-M", price: "499", stock: "4" } }, } },
                                  headers: auth_headers_for(users(:admin))
    assert_response :success
    assert_equal "active", Product.find(id).status
  end

  test "shoppers can't see a draft" do
    create({ name: "Secret Draft Jacket", status: "draft" })
    slug = response.parsed_body.dig("data", "slug")

    get "/api/v1/products/#{slug}"
    assert_response :not_found
  end

  test "the shop hides drafts from the store team too; the admin product list (status=all) shows them" do
    create({ name: "Team Draft Jacket", status: "draft" })
    headers = auth_headers_for(users(:staff))

    get "/api/v1/products", params: { search: "Team Draft Jacket" }, headers: headers
    assert_empty response.parsed_body.dig("data", "data")

    get "/api/v1/products", params: { search: "Team Draft Jacket", status: "all" }, headers: headers
    assert_equal ["Team Draft Jacket"], response.parsed_body.dig("data", "data").pluck("name")
  end

  test "two saves racing for one SKU: the loser gets a clear message, not a server error" do
    # The model's uniqueness check has passed; the database's unique index refuses the row.
    original_new = Product.method(:new)
    racing = lambda do |*args, **kwargs, &block|
      original_new.call(*args, **kwargs, &block).tap do |product|
        product.define_singleton_method(:save) do |*|
          raise ActiveRecord::RecordNotUnique, 'PG::UniqueViolation: duplicate key value violates unique constraint "index_product_variants_on_sku"'
        end
      end
    end

    Product.stub(:new, racing) do
      create({ name: "Race Tee", status: "active", category_id: categories(:clothing).id,
               variants_attributes: { "0" => { name: "M", sku: "RACE-M", price: "499", stock: "1" } }, })
    end
    assert_response :unprocessable_entity
    assert_equal ["Variants sku has already been taken"], response.parsed_body["error"]
  end
end
