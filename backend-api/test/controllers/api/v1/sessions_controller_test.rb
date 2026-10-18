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
          password: "password123",
        }, as: :json

        assert_response :success
        json_response = response.parsed_body
        assert json_response["data"].present? || json_response["token"].present? || json_response["access_token"].present?
      end

      test "login with invalid password returns unauthorized" do
        post api_v1_login_url, params: {
          email_address: @user.email_address,
          password: "wrongpassword",
        }, as: :json

        assert_response :unauthorized
      end

      # -------------------------------------------------------------
      # Token Refresh Tests
      # -------------------------------------------------------------
      test "refresh with legitimately expired token succeeds and returns new token" do
        expired_token = JsonWebToken.encode({ user_id: @user.id }, 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{expired_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token") || json["token"]
        assert new_token.present?

        # Verify new token is valid and not expired
        decoded = JsonWebToken.decode(new_token)
        assert_not_nil decoded
        assert_equal @user.id, decoded[:user_id]
      end

      test "refresh with forged token is strictly rejected as unauthorized" do
        forged_token = JWT.encode({ user_id: @user.id, exp: 1.hour.ago.to_i }, "attacker_bogus_key", "HS256")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{forged_token}" },
             as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal false, json["success"]
      end

      test "refresh with alg none token is strictly rejected as unauthorized" do
        none_token = JWT.encode({ user_id: @user.id, exp: 1.hour.ago.to_i }, nil, "none")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{none_token}" },
             as: :json

        assert_response :unauthorized
      end

      test "refresh without authorization header is rejected" do
        post api_v1_refresh_url, as: :json
        assert_response :unauthorized
      end

      test "refresh with valid token for non-existent user is rejected" do
        ghost_token = JsonWebToken.encode({ user_id: 999999 }, 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{ghost_token}" },
             as: :json

        assert_response :unauthorized
      end

      test "refresh with token expired beyond max grace period is rejected as unauthorized" do
        excessively_old_token = JsonWebToken.encode({ user_id: @user.id }, 8.days.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{excessively_old_token}" },
             as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal false, json["success"]
      end

      test "refresh with session exceeding maximum session lifetime is rejected" do
        expired_session_token = JsonWebToken.encode({
          user_id: @user.id,
          auth_time: (JsonWebToken::MAX_SESSION_LIFETIME + 1.day).ago.to_i,
        }, 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{expired_session_token}" },
             as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal false, json["success"]
        assert_includes json["error"], "Session expired"
      end

      test "refresh carries forward original auth_time within session lifetime" do
        original_auth_time = 10.days.ago.to_i
        valid_token = JsonWebToken.encode({
          user_id: @user.id,
          auth_time: original_auth_time,
        }, 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{valid_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token") || json["token"]
        assert new_token.present?

        decoded = JsonWebToken.decode(new_token)
        assert_equal original_auth_time, decoded[:auth_time]
      end

      test "refresh with missing auth_time in token is strictly rejected as unauthorized" do
        token_without_auth_time = JWT.encode({
          user_id: @user.id,
          exp: 1.hour.ago.to_i,
        }, JsonWebToken.secret_key, "HS256")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{token_without_auth_time}" },
             as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal false, json["success"]
      end

      test "refresh with malformed auth_time is strictly rejected as unauthorized" do
        malformed_token = JWT.encode({
          user_id: @user.id,
          exp: 1.hour.ago.to_i,
          auth_time: "corrupted_timestamp",
        }, JsonWebToken.secret_key, "HS256")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{malformed_token}" },
             as: :json

        assert_response :unauthorized
      end

      test "refresh with negative auth_time is strictly rejected as unauthorized" do
        negative_token = JWT.encode({
          user_id: @user.id,
          exp: 1.hour.ago.to_i,
          auth_time: -500,
        }, JsonWebToken.secret_key, "HS256")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{negative_token}" },
             as: :json

        assert_response :unauthorized
      end

      test "refresh with future auth_time is strictly rejected as unauthorized" do
        future_token = JWT.encode({
          user_id: @user.id,
          exp: 1.hour.ago.to_i,
          auth_time: 2.hours.from_now.to_i,
        }, JsonWebToken.secret_key, "HS256")

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{future_token}" },
             as: :json

        assert_response :unauthorized
      end

      test "refresh right at 90-day session boundary succeeds and preserves auth_time" do
        boundary_auth_time = (JsonWebToken::MAX_SESSION_LIFETIME - 1.hour).ago.to_i
        valid_token = JsonWebToken.encode({
          user_id: @user.id,
          auth_time: boundary_auth_time,
        }, 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{valid_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token") || json["token"]

        decoded = JsonWebToken.decode(new_token)
        assert_not_nil decoded
        assert_equal boundary_auth_time, decoded[:auth_time]
      end

      test "login response issues token containing valid auth_time" do
        post api_v1_login_url, params: {
          email_address: @user.email_address,
          password: "password123",
        }, as: :json

        assert_response :success
        json = response.parsed_body
        token = json.dig("data", "token") || json["token"] || json["access_token"]
        assert token.present?

        decoded = JsonWebToken.decode(token)
        assert_not_nil decoded
        assert decoded[:auth_time].present?
        assert_operator decoded[:auth_time], :<=, Time.current.to_i
        assert_operator decoded[:auth_time], :>, 1.minute.ago.to_i
      end
    end
  end
end
