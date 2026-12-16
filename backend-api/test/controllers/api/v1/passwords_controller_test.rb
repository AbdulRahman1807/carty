require "test_helper"

module Api
  module V1
    class PasswordsControllerTest < ActionDispatch::IntegrationTest
      test "a reset email is sent for a customer's address" do
        assert_enqueued_emails 1 do
          post api_v1_passwords_url, params: { email: users(:customer).email_address }, as: :json
        end
        assert_response :success
      end

      test "no reset email is sent for the shared guest-checkout account, and the answer is the same" do
        guest = User.guest_checkout_for!(organizations(:default))

        assert_no_enqueued_emails do
          post api_v1_passwords_url, params: { email: guest.email_address }, as: :json
        end
        assert_response :success
      end

      test "a list or an object in place of the password is refused, and changes nothing" do
        user = users(:customer)
        token = user.generate_token_for(:password_reset)

        [{ password: ["x"] }, { password: { a: 1 } }, { password: "a\u0000b" }].each do |body|
          patch api_v1_password_url(token), params: body, as: :json
          assert_response :unprocessable_entity, body.inspect
        end

        assert user.reload.authenticate("password123"), "the password is unchanged"
        assert_nil user.password_changed_at
      end

      test "a reset without a new password is refused, and changes nothing" do
        user = users(:customer)
        token = user.generate_token_for(:password_reset)
        session, = UserSession.issue!(user)

        [{ password: "", password_confirmation: "" }, { password: "   ", password_confirmation: "   " }, {}].each do |body|
          patch api_v1_password_url(token), params: body, as: :json
          assert_response :unprocessable_entity, body.inspect
          assert_equal "Choose a new password", response.parsed_body["error"]
        end

        user.reload
        assert user.authenticate("password123"), "the password is unchanged"
        assert_nil user.password_changed_at
        assert session.reload.active?, "no one is signed out"

        patch api_v1_password_url(token), params: { password: "a-new-password", password_confirmation: "a-new-password" }, as: :json
        assert_response :success, "the link still works"
      end

      test "a link that is made up, expired or already used is not found" do
        user = users(:customer)
        token = user.generate_token_for(:password_reset)
        patch api_v1_password_url(token), params: { password: "a-new-password", password_confirmation: "a-new-password" }, as: :json
        assert_response :success

        expired = user.reload.generate_token_for(:password_reset)
        travel 16.minutes do
          ["not-a-token", token, expired].each do |dead|
            patch api_v1_password_url(dead), params: { password: "another-password", password_confirmation: "another-password" }, as: :json
            assert_response :not_found
            assert_equal "Invalid or expired reset token", response.parsed_body["error"]
          end
        end
      end

      test "only asking for a reset and setting the new password are routed" do
        routes = Rails.application.routes.routes.select { |route| route.defaults[:controller] == "api/v1/passwords" }

        assert_equal [%w[PATCH update], %w[POST create], %w[PUT update]], routes.map { |route| [route.verb, route.defaults[:action]] }.sort
      end
    end
  end
end
