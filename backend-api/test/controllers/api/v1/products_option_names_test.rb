# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class ProductsOptionNamesTest < ActionDispatch::IntegrationTest
      setup do
        @product = products(:tshirt)
        @owner = users(:admin)
      end

      def save_variants_and_options(option_names, variants, format: :json)
        patch api_v1_product_url(@product),
              params: { product: { option_names: option_names, variants_attributes: variants } },
              headers: auth_headers_for(@owner), as: format
      end

      def black_medium
        [{ id: @product.variants.first.id, name: "Black / M", sku: "TEE-M", price: 30, stock: 5, is_active: true }]
      end

      test "the store sets option names, and the product shows them" do
        save_variants_and_options(["Colour", "Size"], black_medium)

        assert_response :success
        assert_equal ["Colour", "Size"], response.parsed_body["data"]["option_names"]
        get api_v1_product_url(@product.slug)
        assert_equal ["Colour", "Size"], response.parsed_body["data"]["option_names"]
      end

      test "one option name is enough, each variant being one of its values" do
        save_variants_and_options(["Size"], [{ id: @product.variants.first.id, name: "Medium" }])
        assert_response :success
        assert_equal ["Size"], @product.reload.option_names

        save_variants_and_options(["Size"], [{ id: @product.variants.first.id, name: "Black / M" }])
        assert_response :unprocessable_content
      end

      test "an empty list clears them, as JSON and as a form with one blank entry" do
        @product.update!(option_names: ["Colour", "Size"], variants_attributes: black_medium)

        save_variants_and_options([], [], format: :json)
        assert_response :success
        assert_empty @product.reload.option_names

        @product.update!(option_names: ["Colour", "Size"])
        patch api_v1_product_url(@product), params: { product: { option_names: [""] } }, headers: auth_headers_for(@owner)
        assert_response :success
        assert_empty @product.reload.option_names
      end

      test "leaving option names out of an update leaves them as they are" do
        @product.update!(option_names: ["Colour", "Size"], variants_attributes: black_medium)

        patch api_v1_product_url(@product), params: { product: { name: "Renamed" } }, headers: auth_headers_for(@owner), as: :json

        assert_response :success
        assert_equal ["Colour", "Size"], @product.reload.option_names
      end

      test "a variant that doesn't follow the option names is refused, and nothing is saved" do
        save_variants_and_options(["Colour", "Size"], [{ id: @product.variants.first.id, name: "Medium" }])

        assert_response :unprocessable_content
        assert_empty @product.reload.option_names
        assert_equal "Medium", @product.variants.first.name
      end
    end
  end
end
