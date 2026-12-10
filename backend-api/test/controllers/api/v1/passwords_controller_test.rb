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
        guest = User.create!(
          email_address: "#{User::GUEST_CHECKOUT_EMAIL_PREFIX}#{organizations(:default).slug}@example.local",
          password: "password123", role: :customer, name: "Guest Checkout", organization: organizations(:default)
        )

        assert_no_enqueued_emails do
          post api_v1_passwords_url, params: { email: guest.email_address }, as: :json
        end
        assert_response :success
      end

      test "only asking for a reset and setting the new password are routed" do
        routes = Rails.application.routes.routes.select { |route| route.defaults[:controller] == "api/v1/passwords" }

        assert_equal [%w[PATCH update], %w[POST create], %w[PUT update]], routes.map { |route| [route.verb, route.defaults[:action]] }.sort
      end
    end
  end
end
