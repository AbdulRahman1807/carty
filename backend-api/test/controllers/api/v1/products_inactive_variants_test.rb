# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class ProductsInactiveVariantsTest < ActionDispatch::IntegrationTest
      setup do
        @product = products(:tshirt)
        @product.variants.create!(name: "Switched off", sku: "TEE-OFF", price: 20, stock: 5, is_active: false)
      end

      def names_in(body)
        body.pluck("name")
      end

      test "a shopper is not sent sizes that are switched off, on the product or in the list" do
        get api_v1_product_url(@product.slug)
        assert_response :success
        assert_not_includes names_in(response.parsed_body["data"]["variants"]), "Switched off"

        get api_v1_products_url
        listed = response.parsed_body["data"]["data"].find { |p| p["id"] == @product.id }
        assert_not_includes names_in(listed["variants"]), "Switched off"
        assert_includes names_in(listed["variants"]), "Medium"
      end

      test "the store team is sent every size, so the edit form can switch one back on" do
        headers = auth_headers_for(users(:admin))

        get api_v1_product_url(@product.slug), headers: headers
        assert_includes names_in(response.parsed_body["data"]["variants"]), "Switched off"

        get api_v1_products_url, headers: headers
        listed = response.parsed_body["data"]["data"].find { |p| p["id"] == @product.id }
        assert_includes names_in(listed["variants"]), "Switched off"

        patch api_v1_product_url(@product), params: { product: { name: "Renamed" } }, headers: headers, as: :json
        assert_includes names_in(response.parsed_body["data"]["variants"]), "Switched off"
      end

      test "listing products does not query variants once per product" do
        3.times { |i| Product.new(name: "Extra #{i}", org_id: @product.org_id, category: @product.category, status: "active").tap { |p| p.variants.build(name: "V", sku: "X-#{i}", price: 1, stock: 1, is_active: true) }.save! }

        queries = []
        callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?('FROM "product_variants"') }
        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { get api_v1_products_url }

        assert_operator queries.size, :<=, 2
      end
    end
  end
end
