# frozen_string_literal: true

require "test_helper"

# The product list's price and "in stock only" filters (GET /products).
class ProductListingFiltersTest < ActionDispatch::IntegrationTest
  setup do
    @tee = products(:tshirt) # Medium: ₹29.99, in stock
    @tee.variants.create!(name: "Premium", sku: "TEE-PREMIUM", price: 900, stock: 0)
  end

  def listed(params)
    get api_v1_products_url, params: params
    assert_response :success
    response.parsed_body.dig("data", "data").pluck("id").include?(@tee.id)
  end

  test "a price range and in stock must be met by the same variant" do
    assert listed(max_price: 100, in_stock: 1), "the ₹29.99 variant is in stock"
    assert listed(min_price: 500), "the ₹900 variant is in the range"
    assert_not listed(min_price: 500, in_stock: 1), "nothing from ₹500 is in stock"
  end

  test "an inactive variant doesn't count for price or stock" do
    @tee.variants.find_by!(sku: "TEE-PREMIUM").update!(stock: 5, is_active: false)

    assert_not listed(min_price: 500)
    assert_not listed(min_price: 500, in_stock: 1)
  end

  test "in_stock=0 lists only products with nothing in stock" do
    assert_not listed(in_stock: 0)

    @tee.variants.update_all(stock: 0)

    assert listed(in_stock: 0)
    assert_not listed(in_stock: 1)
  end

  test "a category's page lists products from subcategories at any depth" do
    clothing = categories(:clothing)
    shirts = Category.create!(org_id: @tee.org_id, name: "Shirts", parent: clothing)
    linen = Category.create!(org_id: @tee.org_id, name: "Linen", parent: shirts)
    @tee.update!(category: linen)
    other = Category.create!(org_id: @tee.org_id, name: "Kitchen")

    assert listed(category_slugs: clothing.slug), "two levels down"
    assert listed(category_slugs: shirts.slug)
    assert listed(category_slugs: "#{other.slug},#{shirts.slug}"), "several categories"
    assert_not listed(category_slugs: other.slug)
  end

  test "an amount that isn't a number is ignored" do
    assert listed(min_price: "abc", max_price: "-5")
  end
end
