require "test_helper"

module Api
  module V1
    class SessionsControllerTest < ActionDispatch::IntegrationTest
      include ActiveSupport::Testing::TimeHelpers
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
        assert json_response.dig("data", "token").present?
      end

      test "the guest-checkout account can't sign in, even with its password" do
        guest = User.guest_checkout_for!(Organization.current_store)
        guest.update!(password: "password123", password_confirmation: "password123")

        post api_v1_login_url, params: { identifier: guest.email_address, password: "password123" }, as: :json

        assert_response :unauthorized
      end

      test "login with invalid password returns unauthorized" do
        post api_v1_login_url, params: {
          email_address: @user.email_address,
          password: "wrongpassword",
        }, as: :json

        assert_response :unauthorized
      end

      test "a list, an object or a NUL byte in place of the password is a wrong password, not an error" do
        [["x"], { a: 1 }, "a\u0000b"].each do |password|
          post api_v1_login_url, params: { email_address: @user.email_address, password: password }, as: :json
          assert_response :unauthorized, password.inspect
        end

        post api_v1_login_url, params: { identifier: ["a@example.com"], password: "password123" }, as: :json
        assert_response :unauthorized
      end

      test "a sign-in for an address with no account still checks a password" do
        checked = 0
        SessionsController.stand_in_user.stub(:authenticate, ->(_password) { checked += 1 and false }) do
          post api_v1_login_url, params: { email_address: "nobody@example.com", password: "wrongpassword" }, as: :json
        end

        assert_response :unauthorized
        assert_equal 1, checked
      end

      # -------------------------------------------------------------
      # Token Refresh Tests
      # -------------------------------------------------------------
      test "refresh with legitimately expired token succeeds and returns new token" do
        expired_token = session_token_for(@user, exp: 1.hour.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{expired_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token")
        assert new_token.present?

        # Verify new token is valid and not expired
        decoded = JsonWebToken.decode(new_token)
        assert_not_nil decoded
        assert_equal @user.id, decoded[:user_id]
      end

      test "a customer's auth cookie outlives the access token so an expired one can still be refreshed" do
        post api_v1_login_url, params: { email_address: @user.email_address, password: "password123" }, as: :json
        assert_response :success
        assert_in_delta UserSession::CUSTOMER_COOKIE_TTL.from_now.to_i, auth_cookie_expiry(response).to_i, 5

        expired_token = session_token_for(@user, exp: 1.hour.ago)
        post api_v1_refresh_url, headers: { "Authorization" => "Bearer #{expired_token}" }, as: :json
        assert_response :success
        assert_in_delta UserSession::CUSTOMER_COOKIE_TTL.from_now.to_i, auth_cookie_expiry(response).to_i, 5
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
        excessively_old_token = session_token_for(@user, exp: 8.days.ago)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{excessively_old_token}" },
             as: :json

        assert_response :unauthorized
        json = response.parsed_body
        assert_equal false, json["success"]
      end

      test "refresh with session exceeding maximum session lifetime is rejected" do
        expired_session_token = session_token_for(@user, exp: 1.hour.ago, auth_time: (JsonWebToken::MAX_SESSION_LIFETIME + 1.day).ago.to_i)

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
        valid_token = session_token_for(@user, exp: 1.hour.ago, auth_time: original_auth_time)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{valid_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token")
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
        valid_token = session_token_for(@user, exp: 1.hour.ago, auth_time: boundary_auth_time)

        post api_v1_refresh_url,
             headers: { "Authorization" => "Bearer #{valid_token}" },
             as: :json

        assert_response :success
        json = response.parsed_body
        assert_equal true, json["success"]
        new_token = json.dig("data", "token")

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
        token = json.dig("data", "token")
        assert token.present?

        decoded = JsonWebToken.decode(token)
        assert_not_nil decoded
        assert decoded[:auth_time].present?
        assert_operator decoded[:auth_time], :<=, Time.current.to_i
        assert_operator decoded[:auth_time], :>, 1.minute.ago.to_i
      end

      # -------------------------------------------------------------
      # Server-side session revocation
      # -------------------------------------------------------------
      test "logout revokes the session so the same token is rejected afterwards" do
        token = session_token_for(@user)
        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token}" }
        assert_response :success

        delete api_v1_logout_url, headers: { "Authorization" => "Bearer #{token}" }, as: :json
        assert_response :success

        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token}" }
        assert_response :unauthorized

        post api_v1_refresh_url, headers: { "Authorization" => "Bearer #{token}" }, as: :json
        assert_response :unauthorized
      end

      test "logout with an expired token still revokes its session" do
        token = session_token_for(@user, exp: 1.hour.ago)
        delete api_v1_logout_url, headers: { "Authorization" => "Bearer #{token}" }, as: :json
        assert_response :success

        post api_v1_refresh_url, headers: { "Authorization" => "Bearer #{token}" }, as: :json
        assert_response :unauthorized
      end

      test "validly signed token without a server-side session is rejected" do
        sessionless = JsonWebToken.encode({ user_id: @user.id, org_id: @user.org_id, role: @user.role })
        get "/api/v1/me", headers: { "Authorization" => "Bearer #{sessionless}" }
        assert_response :unauthorized
      end

      test "login creates a session and logging out one device leaves other sessions active" do
        post api_v1_login_url, params: { email_address: @user.email_address, password: "password123" }, as: :json
        token_a = response.parsed_body.dig("data", "token")
        post api_v1_login_url, params: { email_address: @user.email_address, password: "password123" }, as: :json
        token_b = response.parsed_body.dig("data", "token")
        assert JsonWebToken.decode(token_a)[:jti].present?

        delete api_v1_logout_url, headers: { "Authorization" => "Bearer #{token_a}" }, as: :json

        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_a}" }
        assert_response :unauthorized
        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token_b}" }
        assert_response :success
      end

      test "password reset revokes all existing sessions" do
        token = session_token_for(@user)
        reset_token = @user.generate_token_for(:password_reset)

        patch "/api/v1/passwords/#{reset_token}",
              params: { password: "brandnewpass123", password_confirmation: "brandnewpass123" }, as: :json
        assert_response :success

        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token}" }
        assert_response :unauthorized
      end

      # -------------------------------------------------------------
      # Refresh rotation & reuse detection
      # -------------------------------------------------------------
      def refresh_with(token)
        post api_v1_refresh_url, headers: { "Authorization" => "Bearer #{token}" }, as: :json
        response.parsed_body.dig("data", "token")
      end

      test "refresh rotates the token; the refreshed token stops working after the grace window" do
        old_token = session_token_for(@user)
        new_token = refresh_with(old_token)
        assert_response :success
        assert_not_equal JsonWebToken.decode(old_token)[:jti], JsonWebToken.decode(new_token)[:jti]

        travel(UserSession::ROTATION_GRACE + 1.second) do
          get "/api/v1/me", headers: { "Authorization" => "Bearer #{old_token}" }
          assert_response :unauthorized
          get "/api/v1/me", headers: { "Authorization" => "Bearer #{new_token}" }
          assert_response :success
        end
      end

      test "replaying a rotated refresh token after the grace window revokes the whole session" do
        stolen = session_token_for(@user)
        legit = refresh_with(stolen)

        travel(UserSession::ROTATION_GRACE + 1.second) do
          refresh_with(stolen)
          assert_response :unauthorized
          assert_includes response.parsed_body["error"], "security"

          # The legitimate holder's newer token is revoked too (session killed on theft signal)
          get "/api/v1/me", headers: { "Authorization" => "Bearer #{legit}" }
          assert_response :unauthorized
        end
      end

      test "replaying an older token generation is detected even after further rotations" do
        t_1 = session_token_for(@user)
        t_2 = travel(0) { refresh_with(t_1) }
        t_3 = travel(UserSession::ROTATION_GRACE + 1.second) { refresh_with(t_2) }
        assert t_3.present?

        travel(2 * (UserSession::ROTATION_GRACE + 1.second)) do
          refresh_with(t_1) # two generations old
          assert_response :unauthorized
          get "/api/v1/me", headers: { "Authorization" => "Bearer #{t_3}" }
          assert_response :unauthorized, "theft signal must revoke the current token too"
        end
      end

      test "grace refreshes do not extend the grace window or mint new credentials" do
        t_1 = session_token_for(@user)
        t_2 = refresh_with(t_1)
        within = travel(UserSession::ROTATION_GRACE - 5.seconds) { refresh_with(t_1) }
        assert_equal JsonWebToken.decode(t_2)[:jti], JsonWebToken.decode(within)[:jti]

        travel(UserSession::ROTATION_GRACE + 1.second) do
          refresh_with(t_1)
          assert_response :unauthorized
        end
      end

      test "concurrent refreshes within the grace window both succeed without revoking" do
        token = session_token_for(@user)
        first = refresh_with(token)
        second = refresh_with(token)
        assert_response :success
        assert_equal JsonWebToken.decode(first)[:jti], JsonWebToken.decode(second)[:jti]

        get "/api/v1/me", headers: { "Authorization" => "Bearer #{second}" }
        assert_response :success
      end

      test "logout with a just-rotated token still revokes the session" do
        old_token = session_token_for(@user)
        new_token = refresh_with(old_token)
        delete api_v1_logout_url, headers: { "Authorization" => "Bearer #{old_token}" }, as: :json

        get "/api/v1/me", headers: { "Authorization" => "Bearer #{new_token}" }
        assert_response :unauthorized
      end

      test "deleted accounts cannot refresh or use old sessions" do
        token = session_token_for(@user)
        @user.update_columns(deleted_at: Time.current)

        refresh_with(token)
        assert_response :unauthorized
        get "/api/v1/me", headers: { "Authorization" => "Bearer #{token}" }
        assert_response :unauthorized
      end

      test "password change keeps only the session it issues" do
        other_device = session_token_for(@user)
        this_device = session_token_for(@user)
        patch "/api/v1/account/password",
              params: { current_password: "password123", password: "newpassword456", password_confirmation: "newpassword456" },
              headers: { "Authorization" => "Bearer #{this_device}" }, as: :json
        assert_response :success
        issued = response.parsed_body.dig("data", "token")

        [other_device, this_device].each do |t|
          get "/api/v1/me", headers: { "Authorization" => "Bearer #{t}" }
          assert_response :unauthorized
        end
        get "/api/v1/me", headers: { "Authorization" => "Bearer #{issued}" }
        assert_response :success
      end

      test "exceeding the login rate limit returns 429 JSON instead of erroring" do
        # The rate limiter's store is captured at class load (null store in test); force it over the limit.
        Api::V1::SessionsController.cache_store.stub(:increment, 11) do
          post api_v1_login_url, params: { email_address: @user.email_address, password: "password123" }, as: :json
        end
        assert_response :too_many_requests
        assert_equal false, response.parsed_body["success"]
      end

      private

      def auth_cookie_expiry(response)
        header = Array(response.headers["Set-Cookie"]).join("\n")
        Time.httpdate(header[/carty_auth_token=[^;]+;.*?expires=([^;]+)/mi, 1])
      end
    end
  end
end
