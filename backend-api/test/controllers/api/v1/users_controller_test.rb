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
          phone_number: unique_phone_number,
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

      test "customer strictly CANNOT elevate their own role through profile updates" do
        %w[owner staff].each do |role|
          patch api_v1_user_url(@customer),
                headers: auth_headers_for(@customer),
                params: { user: { name: "Hacker Attempt", role: role } }, as: :json

          assert_response :success
          @customer.reload
          assert_equal "customer", @customer.role, "Customer role must NOT change to #{role}"
          assert_not @customer.store_team?, "Customer must not gain store team privileges"
          assert_equal "Hacker Attempt", @customer.name, "Permitted fields should still update"
        end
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
      # 4. Store team access to customer accounts
      # -------------------------------------------------------------
      test "roles, emails and passwords are never changed through the users endpoint, even by the owner" do
        original_digest = @other_customer.password_digest
        patch api_v1_user_url(@other_customer),
              headers: auth_headers_for(@admin),
              params: { user: { role: "staff", email_address: "taken-over@example.com", password: "newpassword123", name: "Renamed" } },
              as: :json

        assert_response :success
        @other_customer.reload
        assert_equal "customer", @other_customer.role, "Roles change only through Admin::TeamMembersController"
        assert_not_equal "taken-over@example.com", @other_customer.email_address
        assert_equal original_digest, @other_customer.password_digest
        assert_equal "Renamed", @other_customer.name
      end

      test "the owner and staff can list customer accounts" do
        [@admin, users(:staff)].each do |member|
          get api_v1_users_url, headers: auth_headers_for(member), as: :json
          assert_response :success

          ids = response.parsed_body.dig("data", "data").pluck("id")
          assert_includes ids, @other_customer.id
          assert_includes ids, member.id, "a team member sees their own account"
        end
      end

      test "the customers list can leave out the team" do
        get api_v1_users_url(role: "customer"), headers: auth_headers_for(users(:staff)), as: :json
        assert_response :success

        roles = response.parsed_body.dig("data", "data").pluck("role").uniq
        assert_equal ["customer"], roles
      end

      test "the internal guest checkout account isn't listed as a customer" do
        guest = User.guest_checkout_for!(organizations(:default))
        get api_v1_users_url(role: "customer"), headers: auth_headers_for(@admin), as: :json
        assert_response :success
        assert_not_includes response.parsed_body.dig("data", "data").pluck("id"), guest.id
      end

      test "a customer listing users sees only their own account" do
        get api_v1_users_url, headers: auth_headers_for(@customer), as: :json
        assert_response :success

        assert_equal [@customer.id], response.parsed_body.dig("data", "data").pluck("id")
      end

      test "staff can edit a customer's name but not another team member's account" do
        staff = users(:staff)
        patch api_v1_user_url(@other_customer), headers: auth_headers_for(staff), params: { user: { name: "Fixed Typo" } }, as: :json
        assert_response :success
        assert_equal "Fixed Typo", @other_customer.reload.name

        patch api_v1_user_url(@admin), headers: auth_headers_for(staff), params: { user: { name: "Not Yours" } }, as: :json
        assert_response :forbidden
        assert_equal "Carty Admin", @admin.reload.name
      end

      test "only the owner can delete a customer account, and never a team account this way" do
        delete api_v1_user_url(@other_customer), headers: auth_headers_for(users(:staff)), as: :json
        assert_response :forbidden
        assert User.exists?(@other_customer.id)

        delete api_v1_user_url(users(:staff)), headers: auth_headers_for(@admin), as: :json
        assert_response :forbidden
        assert User.exists?(users(:staff).id)

        delete api_v1_user_url(@other_customer), headers: auth_headers_for(@admin), as: :json
        assert_response :success
        assert @other_customer.reload.deleted?
      end

      test "the owner can't delete the guest-checkout account, which would wipe every guest order" do
        guest = User.guest_checkout_for!(organizations(:default))

        delete api_v1_user_url(guest), headers: auth_headers_for(@admin), as: :json

        assert_response :not_found
        assert_not guest.reload.deleted?
      end

      test "the owner deleting a customer anonymizes the account, keeps their orders and logs it" do
        order = Order.create!(organization: organizations(:default), user: @other_customer,
                              order_number: "ORD-DEL-#{SecureRandom.hex(4)}", status: "delivered",
                              payment_status: "paid", total: 100)
        original_email = @other_customer.email_address

        assert_difference -> { ActivityEvent.where(action: "customer.deleted").count }, 1 do
          delete api_v1_user_url(@other_customer), headers: auth_headers_for(@admin), as: :json
        end

        assert_response :success
        @other_customer.reload
        assert @other_customer.deleted?
        assert_equal "Deleted User", @other_customer.name
        assert_nil @other_customer.phone_number
        assert_not_equal original_email, @other_customer.email_address
        assert_equal @other_customer.id, order.reload.user_id

        event = ActivityEvent.where(action: "customer.deleted").last
        assert_equal @admin.id, event.actor_id
        assert_not_includes event.subject_label.to_s, original_email

        get api_v1_users_url(role: "customer"), headers: auth_headers_for(@admin), as: :json
        assert_response :success
        assert_not_includes response.parsed_body.dig("data", "data").pluck("id"), @other_customer.id
      end

      test "accounts can't be created through the users endpoint" do
        assert_no_difference("User.count") do
          post "/api/v1/users", params: { user: { email_address: "made-up@example.com", password: "password123" } },
                                headers: auth_headers_for(@admin), as: :json
        end
        assert_response :not_found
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
        valid_session_token = session_token_for(@customer, exp: 1.hour.from_now, auth_time: 30.days.ago.to_i)

        get api_v1_me_url,
            headers: { "Authorization" => "Bearer #{valid_session_token}" },
            as: :json

        assert_response :success
      end
    end
  end
end
