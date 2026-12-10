# test/controllers/api/v1/registrations_controller_test.rb
require "test_helper"

module Api
  module V1
    class RegistrationsControllerTest < ActionDispatch::IntegrationTest
      test "public registration creates customer account successfully" do
        assert_difference("User.count", 1) do
          post api_v1_signup_url, params: {
            user: {
              name: "New Shopper",
              email_address: "shopper_#{SecureRandom.hex(4)}@example.com",
              phone_number: unique_phone_number,
              password: "Password123!",
              password_confirmation: "Password123!",
            },
          }, as: :json
        end

        assert_response :created
        json = response.parsed_body
        assert_equal true, json["success"]
        assert_equal "User registered successfully", json["message"]
        assert_equal "customer", json.dig("data", "user", "role")
        assert json.dig("data", "token").present?
        decoded = JsonWebToken.decode(json.dig("data", "token"))
        assert_not_nil decoded
        assert decoded[:auth_time].present?
        assert_operator decoded[:auth_time], :<=, Time.current.to_i
        assert_operator decoded[:auth_time], :>, 1.minute.ago.to_i

        created_user = User.find_by(email_address: json.dig("data", "user", "email"))
        assert_equal "customer", created_user.role
      end

      test "public registration strictly rejects privilege escalation when role owner is submitted" do
        email = "attacker_admin_#{SecureRandom.hex(4)}@example.com"
        assert_difference("User.count", 1) do
          post api_v1_signup_url, params: {
            user: {
              name: "Attacker Wanting Owner",
              email_address: email,
              phone_number: unique_phone_number,
              password: "Password123!",
              password_confirmation: "Password123!",
              role: "owner",
            },
          }, as: :json
        end

        assert_response :created
        json = response.parsed_body
        assert_equal "customer", json.dig("data", "user", "role"), "Response must report customer role, never owner"

        created_user = User.find_by(email_address: email)
        assert_equal "customer", created_user.role, "Database role must be customer, never owner"
        assert_not created_user.store_team?, "User must not have store team privileges"
      end

      test "public registration strictly rejects privilege escalation when role staff is submitted" do
        email = "attacker_mgr_#{SecureRandom.hex(4)}@example.com"
        assert_difference("User.count", 1) do
          post api_v1_signup_url, params: {
            user: {
              name: "Attacker Wanting Staff",
              email_address: email,
              password: "Password123!",
              password_confirmation: "Password123!",
              role: "staff",
            },
          }, as: :json
        end

        assert_response :created
        created_user = User.find_by(email_address: email)
        assert_equal "customer", created_user.role, "Database role must be customer, never staff"
        assert_not created_user.staff?, "User must not have staff privileges"
      end

      test "public registration ignores submitted org_id and assigns valid default organization" do
        email = "shopper_org_#{SecureRandom.hex(4)}@example.com"
        post api_v1_signup_url, params: {
          user: {
            name: "Shopper Arbitrary Org",
            email_address: email,
            password: "Password123!",
            password_confirmation: "Password123!",
            org_id: 999999,
          },
        }, as: :json

        assert_response :created
        created_user = User.find_by(email_address: email)
        assert_not_equal 999999, created_user.org_id
        assert_not_nil created_user.organization
      end

      test "nobody can sign up with the store's guest-checkout address" do
        store = Organization.current_store
        assert_no_difference("User.count") do
          post api_v1_signup_url, params: {
            user: {
              email_address: "guest-orders+#{store.slug}@example.local",
              password: "Password123!",
              password_confirmation: "Password123!",
            },
          }, as: :json
        end

        assert_response :unprocessable_entity
        assert_nil User.find_by(email_address: "guest-orders+#{store.slug}@example.local", org_id: store.id)
      end

      test "public registration returns unprocessable_entity on validation failure" do
        assert_no_difference("User.count") do
          post api_v1_signup_url, params: {
            user: {
              email_address: "invalid-email",
              password: "short",
            },
          }, as: :json
        end

        assert_response :unprocessable_entity
        json = response.parsed_body
        assert_equal false, json["success"]
        assert json["error"].present?
      end
    end
  end
end
