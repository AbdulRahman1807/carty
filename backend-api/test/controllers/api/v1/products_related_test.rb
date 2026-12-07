# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class ProductsRelatedTest < ActionDispatch::IntegrationTest
      setup do
        @org = organizations(:default)
        @tee = products(:tshirt)
        @shoes = Category.create!(name: "Shoes", org_id: @org.id, is_active: true)
      end

      test "lists other products on sale from the same category, never the product itself" do
        sibling = create_product("Hoodie", category: @tee.category)

        get related_api_v1_product_url(@tee.slug)

        assert_response :success
        ids = response.parsed_body["data"].pluck("id")
        assert_equal [sibling.id], ids
      end

      test "leaves out other categories, drafts, archived products and products with nothing to buy" do
        create_product("Sneakers", category: @shoes)
        create_product("Draft hoodie", category: @tee.category, status: "draft")
        create_product("Archived hoodie", category: @tee.category, status: "archived")
        create_product("Switched-off hoodie", category: @tee.category, variants: [{ is_active: false }])

        get related_api_v1_product_url(@tee.slug)

        assert_response :success
        assert_empty response.parsed_body["data"]
      end

      test "lists products in stock first, then the best rated" do
        sold_out = create_product("Sold out", category: @tee.category, variants: [{ stock: 0 }], average_rating: 5)
        plain = create_product("Plain", category: @tee.category, average_rating: 3)
        loved = create_product("Loved", category: @tee.category, average_rating: 4.5)

        get related_api_v1_product_url(@tee.slug)

        assert_equal [loved.id, plain.id, sold_out.id], response.parsed_body["data"].pluck("id")
      end

      test "limit defaults to 8 and is capped at 12" do
        14.times { |i| create_product("Item #{i}", category: @tee.category) }

        get related_api_v1_product_url(@tee.slug)
        assert_equal 8, response.parsed_body["data"].size

        get related_api_v1_product_url(@tee.slug), params: { limit: 50 }
        assert_equal 12, response.parsed_body["data"].size

        get related_api_v1_product_url(@tee.slug), params: { limit: 3 }
        assert_equal 3, response.parsed_body["data"].size
      end

      test "a product without a category has no related products" do
        draft = create_product("No category", category: nil, status: "draft")
        create_product("Hoodie", category: @tee.category)

        get related_api_v1_product_url(draft.slug), headers: auth_headers_for(users(:admin))

        assert_response :success
        assert_empty response.parsed_body["data"]
      end

      test "the store team browsing the shop sees only what shoppers see" do
        create_product("Draft hoodie", category: @tee.category, status: "draft")

        get related_api_v1_product_url(@tee.slug), headers: auth_headers_for(users(:admin))

        assert_response :success
        assert_empty response.parsed_body["data"]
      end

      test "an unknown product is not found, and so is a draft for a shopper" do
        get related_api_v1_product_url("no-such-product")
        assert_response :not_found

        draft = create_product("Hidden", category: @tee.category, status: "draft")
        get related_api_v1_product_url(draft.slug)
        assert_response :not_found
      end

      test "adding the related action leaves showing a product by slug working" do
        get api_v1_product_url(@tee.slug)

        assert_response :success
        assert_equal @tee.id, response.parsed_body["data"]["id"]
      end

      test "the products list can be limited to some ids, still only what is on sale" do
        sibling = create_product("Hoodie", category: @tee.category)
        draft = create_product("Draft hoodie", category: @tee.category, status: "draft")
        create_product("Other", category: @tee.category)

        get api_v1_products_url, params: { ids: "#{@tee.id},#{sibling.id},#{draft.id},abc,0,999999" }

        assert_response :success
        assert_equal [@tee.id, sibling.id].sort, response.parsed_body["data"]["data"].pluck("id").sort
      end

      private

      def create_product(name, category:, status: "active", variants: [{}], average_rating: 0)
        product = Product.new(name: name, org_id: @org.id, category: category, status: status, average_rating: average_rating)
        variants.each_with_index do |overrides, index|
          product.variants.build({ name: "Default", sku: "#{name.parameterize}-#{index}", price: 100, stock: 10, is_active: true }.merge(overrides))
        end
        product.save!
        product
      end
    end
  end
end
