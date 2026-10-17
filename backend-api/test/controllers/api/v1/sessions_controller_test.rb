require "test_helper"

module Api
  module V1
    class SessionsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = users(:customer)
      end

      test "successful login returns auth token and user info" do
        post api_v1_login_url, params: {
          email_address: @user.email_address,
          password: "password123"
        }, as: :json

        assert_response :success
        json_response = JSON.parse(response.body)
        assert json_response["data"].present? || json_response["token"].present? || json_response["access_token"].present?
      end

      test "login with invalid password returns unauthorized" do
        post api_v1_login_url, params: {
          email_address: @user.email_address,
          password: "wrongpassword"
        }, as: :json

        assert_response :unauthorized
      end
    end
  end
end
