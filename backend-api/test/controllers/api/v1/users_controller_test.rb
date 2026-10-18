# test/controllers/api/v1/users_controller_test.rb
require "test_helper"

module Api
  module V1
    class UsersControllerTest < ActionDispatch::IntegrationTest
      setup do
        @admin = users(:admin)
        @customer = users(:customer)
        @other_customer = User.create!(
          email_address: "other_customer_#{SecureRandom.hex(4)}@example.com",
          password: "password123",
          role: :customer,
          name: "Other Customer",
          phone_number: "987654#{rand(1000..9999)}",
          organization: organizations(:default)
        )
      end

      # -------------------------------------------------------------
      # 1. Unauthenticated Access
      # -------------------------------------------------------------
      test "unauthenticated requests to /api/v1/me are rejected" do
        get api_v1_me_url, as: :json
        assert_response :unauthorized
      end

      test "unauthenticated requests to /api/v1/users are rejected" do
        get api_v1_users_url, as: :json
        assert_response :unauthorized
      end

      # -------------------------------------------------------------
      # 2. Customer Profile Reading
      # -------------------------------------------------------------
      test "customer can view their own profile via /api/v1/me" do
        get api_v1_me_url, headers: auth_headers_for(@customer), as: :json
        assert_response :success

        json = response.parsed_body
        user_data = json["data"] || json
        assert_equal @customer.id, user_data["id"]
        assert_equal @customer.email_address, user_data["email_address"]
      end

      test "customer can view their own record via /api/v1/users/:id" do
        get api_v1_user_url(@customer), headers: auth_headers_for(@customer), as: :json
        assert_response :success

        json = response.parsed_body
        user_data = json["data"] || json
        assert_equal @customer.id, user_data["id"]
      end

      # -------------------------------------------------------------
      # 3. Privilege Escalation Defenses (Customer Profile Updates)
      # -------------------------------------------------------------
      test "customer can update their own legitimate profile attributes" do
        patch api_v1_user_url(@customer),
              headers: auth_headers_for(@customer),
              params: {
                user: {
                  name: "Updated Customer Name",
                  phone_number: "9876549999",
                },
              }, as: :json

        assert_response :success
        @customer.reload
        assert_equal "Updated Customer Name", @customer.name
        assert_equal "9876549999", @customer.phone_number
      end

      test "customer strictly CANNOT elevate their own role to admin through profile updates" do
        assert_equal "customer", @customer.role

        patch api_v1_user_url(@customer),
              headers: auth_headers_for(@customer),
              params: {
                user: {
                  name: "Hacker Attempt",
                  role: "admin",
                },
              }, as: :json

        assert_response :success
        @customer.reload
        assert_equal "customer", @customer.role, "Customer role must NOT change to admin"
        assert_not @customer.admin?, "Customer must not gain admin privileges"
        assert_equal "Hacker Attempt", @customer.name, "Permitted fields should still update"
      end

      test "customer strictly CANNOT elevate their own role to manager through profile updates" do
        assert_equal "customer", @customer.role

        patch api_v1_user_url(@customer),
              headers: auth_headers_for(@customer),
              params: {
                user: {
                  role: "manager",
                },
              }, as: :json

        assert_response :success
        @customer.reload
        assert_equal "customer", @customer.role, "Customer role must NOT change to manager"
        assert_not @customer.manager?, "Customer must not gain manager privileges"
      end

      test "customer CANNOT update another customer profile" do
        patch api_v1_user_url(@other_customer),
              headers: auth_headers_for(@customer),
              params: {
                user: {
                  name: "Malicious Tampering",
                },
              }, as: :json

        # CanCanCan raises AccessDenied
        assert_response :forbidden
        @other_customer.reload
        assert_equal "Other Customer", @other_customer.name
      end

      # -------------------------------------------------------------
      # 4. Legitimate Administrator Role Management
      # -------------------------------------------------------------
      test "authorized administrator CAN legitimately update a user role" do
        assert_equal "customer", @other_customer.role

        patch api_v1_user_url(@other_customer),
              headers: auth_headers_for(@admin),
              params: {
                user: {
                  role: "manager",
                },
              }, as: :json

        assert_response :success
        @other_customer.reload
        assert_equal "manager", @other_customer.role, "Administrator must retain authority to update roles"
      end

      test "administrator can list users" do
        get api_v1_users_url, headers: auth_headers_for(@admin), as: :json
        assert_response :success

        json = response.parsed_body
        assert json["data"].present?
      end

      # -------------------------------------------------------------
      # 5. Normal Authentication auth_time Timestamp Validation
      # -------------------------------------------------------------
      test "normal authentication strictly rejects token with missing auth_time" do
        token_without_auth_time = JWT.encode({
          user_id: @customer.id,
          exp: 1.hour.from_now.to_i,
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{token_without_auth_time}" },
            as: :json

        assert_response :unauthorized
      end

      test "normal authentication strictly rejects token with malformed auth_time" do
        malformed_token = JWT.encode({
          user_id: @customer.id,
          exp: 1.hour.from_now.to_i,
          auth_time: "non_numeric_timestamp",
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{malformed_token}" },
            as: :json

        assert_response :unauthorized
      end

      test "normal authentication strictly rejects token with negative auth_time" do
        negative_token = JWT.encode({
          user_id: @customer.id,
          exp: 1.hour.from_now.to_i,
          auth_time: -999,
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{negative_token}" },
            as: :json

        assert_response :unauthorized
      end

      test "normal authentication strictly rejects token with future auth_time" do
        future_token = JWT.encode({
          user_id: @customer.id,
          exp: 2.hours.from_now.to_i,
          auth_time: 1.hour.from_now.to_i,
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{future_token}" },
            as: :json

        assert_response :unauthorized
      end

      test "normal authentication strictly rejects token whose session exceeds 90 days" do
        expired_session_token = JWT.encode({
          user_id: @customer.id,
          exp: 1.hour.from_now.to_i,
          auth_time: (JsonWebToken::MAX_SESSION_LIFETIME + 1.day).ago.to_i,
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{expired_session_token}" },
            as: :json

        assert_response :unauthorized
      end

      test "normal authentication succeeds with token within 90-day session lifetime" do
        valid_session_token = JWT.encode({
          user_id: @customer.id,
          exp: 1.hour.from_now.to_i,
          auth_time: 30.days.ago.to_i,
        }, JsonWebToken.secret_key, "HS256")

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{valid_session_token}" },
            as: :json

        assert_response :success
      end
    end
  end
end
