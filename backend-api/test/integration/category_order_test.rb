# frozen_string_literal: true

require "test_helper"

# Categories are put in order by dragging them in the admin; each parent's categories have their own order.
class CategoryOrderTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @clothing = categories(:clothing)
    @shoes = Category.create!(name: "Shoes", organization: @store)
    @bags = Category.create!(name: "Bags", organization: @store)
    @staff = auth_headers_for(users(:staff))
  end

  def reorder(ids, parent_id: nil, headers: @staff)
    put "/api/v1/categories/reorder", params: { parent_id: parent_id, ids: ids }, headers: headers, as: :json
  end

  def top_level_names
    get "/api/v1/categories", params: { per_page: 100 }
    response.parsed_body.dig("data", "data").select { |c| c["parent_id"].nil? }.pluck("name")
  end

  test "a new category goes last among its siblings" do
    assert_equal([0, 1, 2], [@clothing, @shoes, @bags].map { |c| c.reload.position })
    assert_equal %w[Clothing Shoes Bags], top_level_names
  end

  test "the team drags categories into a new order, and the list and the homepage follow it" do
    reorder([@bags.id, @clothing.id, @shoes.id])
    assert_response :success
    assert_equal %w[Bags Clothing Shoes], response.parsed_body.dig("data", "data").pluck("name")
    assert_equal %w[Bags Clothing Shoes], top_level_names
    assert_equal "categories.reordered", ActivityEvent.where(org_id: @store.id).order(:id).last.action

    HomepageSection.create!(organization: @store, kind: "categories", title: "Shop by category", position: 0)
    get "/api/v1/storefront/home", as: :json
    assert_equal %w[Bags Clothing Shoes], response.parsed_body.dig("data", "sections", 0, "categories").pluck("name")
  end

  test "sub-categories are ordered under their own parent" do
    socks = Category.create!(name: "Socks", parent: @clothing, organization: @store)
    tees = Category.create!(name: "Tees", parent: @clothing, organization: @store)
    assert_equal [0, 1], [socks.position, tees.position]

    reorder([tees.id, socks.id], parent_id: @clothing.id)
    assert_response :success
    assert_equal [1, 0], [socks.reload.position, tees.reload.position]
    assert_equal [0, 1, 2], [@clothing, @shoes, @bags].map { |c| c.reload.position }, "the top level is untouched"
  end

  test "a category moved under another parent goes last there" do
    Category.create!(name: "Socks", parent: @clothing, organization: @store)
    @bags.update!(parent: @clothing)
    assert_equal 1, @bags.reload.position
  end

  test "the order must name every category under the parent exactly once" do
    reorder([@bags.id, @clothing.id])
    assert_response :unprocessable_entity
    reorder([@bags.id, @clothing.id, @shoes.id, @shoes.id])
    assert_response :unprocessable_entity
    reorder([])
    assert_response :unprocessable_entity
    assert_equal([0, 1, 2], [@clothing, @shoes, @bags].map { |c| c.reload.position })
  end

  test "another store's categories can't be slipped in" do
    other = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
    theirs = Category.create!(name: "Theirs", organization: other)

    reorder([@bags.id, @clothing.id, @shoes.id, theirs.id])
    assert_response :unprocessable_entity
    assert_equal 0, theirs.reload.position
  end

  test "shoppers and visitors can't reorder" do
    reorder([@bags.id, @clothing.id, @shoes.id], headers: auth_headers_for(users(:customer)))
    assert_response :forbidden
    reorder([@bags.id, @clothing.id, @shoes.id], headers: {})
    assert_response :unauthorized
    assert_equal([0, 1, 2], [@clothing, @shoes, @bags].map { |c| c.reload.position })
  end
end
