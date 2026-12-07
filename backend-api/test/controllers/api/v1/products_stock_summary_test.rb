# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class ProductsStockSummaryTest < ActionDispatch::IntegrationTest
      setup do
        @org = organizations(:default)
        @admin = users(:admin)
      end

      test "the admin product list counts active, low stock and out of stock over every product, not one page" do
        summary = lambda do |params = {}|
          get api_v1_products_url(params.merge(status: "all", per_page: 1)), headers: auth_headers_for(@admin), as: :json
          assert_response :success
          response.parsed_body.dig("data", "meta").slice("active_count", "low_stock_count", "out_of_stock_count")
        end
        add = lambda do |name, status, *stocks|
          product = Product.new(name: name, status: status, org_id: @org.id, category: categories(:clothing))
          stocks.each_with_index do |stock, i|
            product.variants.build(name: "#{name} #{i}", sku: "SUM-#{SecureRandom.hex(3)}", price: 100, stock: stock)
          end
          product.save!
        end

        before = summary.call

        add.call("Plenty", "active", 50)                # active
        add.call("Few across variants", "active", 5, 6) # active, low (11 in total)
        add.call("Sold out", "active", 0, 0)            # active, out of stock
        add.call("Switched off, sold out", "inactive", 0) # out of stock, not active
        add.call("Draft without stock", "draft", 0)     # a draft is never "out of stock"

        after = summary.call
        assert_equal 3, after["active_count"] - before["active_count"]
        assert_equal 1, after["low_stock_count"] - before["low_stock_count"]
        assert_equal 2, after["out_of_stock_count"] - before["out_of_stock_count"]
      end

      test "shoppers' product lists don't carry the admin counts" do
        get api_v1_products_url
        assert_response :success
        assert_not_includes response.parsed_body.dig("data", "meta").keys, "active_count"
      end
    end
  end
end
