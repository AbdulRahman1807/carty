# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    # The product form sends each variant's stock as it was when the form opened (stock_was), so
    # a save never writes back a figure that sales or restocks have changed since.
    class ProductsStockEditsTest < ActionDispatch::IntegrationTest
      setup do
        @product = products(:tshirt)
        @variant = product_variants(:tshirt_medium)
        @variant.update_columns(stock: 10)
        @headers = auth_headers_for(users(:admin))
      end

      def save_product(stock:, stock_was:, name: "Renamed tee")
        patch api_v1_product_url(@product), headers: @headers, as: :json, params: {
          product: { name: name, variants_attributes: [{ id: @variant.id, name: @variant.name, sku: @variant.sku,
                                                         price: @variant.price.to_s, stock: stock, stock_was: stock_was, }], },
        }
      end

      test "saving a product leaves the units sold since the form opened sold" do
        @variant.update_columns(stock: 7) # three sold while the form was open

        save_product(stock: 10, stock_was: 10)

        assert_response :success
        assert_equal 7, @variant.reload.stock
        assert_equal "Renamed tee", @product.reload.name
      end

      test "a stock the admin changed is saved when nothing else changed it" do
        save_product(stock: 15, stock_was: 10)

        assert_response :success
        assert_equal 15, @variant.reload.stock
      end

      test "a stock the admin changed is refused, with nothing saved, when sales changed it since" do
        @variant.update_columns(stock: 7)

        save_product(stock: 15, stock_was: 10)

        assert_response :conflict
        assert_match(/changed from 10 to 7/, response.parsed_body["error"].to_s)
        assert_equal 7, @variant.reload.stock
        assert_not_equal "Renamed tee", @product.reload.name
      end

      test "the form's multipart fields (variants_attributes[0][stock_was]) follow the same rule" do
        @variant.update_columns(stock: 7)

        patch api_v1_product_url(@product), headers: @headers, params: {
          product: { name: "Renamed tee", variants_attributes: { "0" => { id: @variant.id, sku: @variant.sku, price: @variant.price.to_s,
                                                                          stock: "10", stock_was: "10", } }, },
        }

        assert_response :success
        assert_equal 7, @variant.reload.stock
      end

      test "the variant endpoint follows the same rule" do
        @variant.update_columns(stock: 7)
        url = api_v1_product_variant_url(@product, @variant)

        patch url, params: { variant: { stock: 10, stock_was: 10, name: "Medium" } }, headers: @headers, as: :json
        assert_response :success
        assert_equal 7, @variant.reload.stock

        patch url, params: { variant: { stock: 20, stock_was: 10 } }, headers: @headers, as: :json
        assert_response :conflict
        assert_equal 7, @variant.reload.stock
      end
    end
  end
end
