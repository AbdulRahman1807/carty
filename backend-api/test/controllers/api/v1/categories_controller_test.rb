require "test_helper"

module Api
  module V1
    class CategoriesControllerTest < ActionDispatch::IntegrationTest
      setup do
        @category = categories(:clothing)
      end

      test "index lists active categories without authentication" do
        get api_v1_categories_url, as: :json

        assert_response :success
        json_response = JSON.parse(response.body)
        assert json_response.is_a?(Hash) || json_response.is_a?(Array)
      end

      test "show category by id without authentication" do
        get api_v1_category_url(@category), as: :json

        assert_response :success
      end
    end
  end
end
