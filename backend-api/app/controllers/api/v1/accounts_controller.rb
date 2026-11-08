# app/controllers/api/v1/accounts_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class AccountsController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      # GET /api/v1/account
      def show
        render_success(
          UserBlueprint.render_as_json(current_user),
          nil,
          "Account profile retrieved successfully"
        )
      end

      # PATCH/PUT /api/v1/account/password
      def change_password
        current_password = params[:current_password]
        new_password = params[:password]
        new_confirmation = params[:password_confirmation]

        if current_password.blank? || new_password.blank?
          return render_error(
            "common.validation_error",
            "Current password and new password are required",
            :unprocessable_entity
          )
        end

        if current_user.change_password!(
          current_password: current_password,
          new_password: new_password,
          new_password_confirmation: new_confirmation
        )
          # Issue a fresh JWT for the current client with the updated auth_time
          new_token = JsonWebToken.encode(
            user_id: current_user.id,
            auth_time: Time.current.to_i
          )
          set_auth_cookie(new_token, expires: current_user.admin? ? nil : 24.hours.from_now)

          render_success(
            { token: new_token },
            nil,
            "Password changed successfully. All previous sessions have been invalidated."
          )
        else
          render_error(
            "common.validation_error",
            current_user.errors.full_messages.join(", "),
            :unprocessable_entity
          )
        end
      end

      # DELETE /api/v1/account
      def destroy
        password = params[:password]
        if password.blank?
          return render_error(
            "common.validation_error",
            "Password confirmation is required to delete your account",
            :unprocessable_entity
          )
        end

        if current_user.anonymize_and_delete!(password)
          clear_auth_cookie
          render_success(
            { deleted: true },
            nil,
            "Your account has been deleted successfully. Active sessions have been revoked."
          )
        else
          render_error(
            "common.validation_error",
            current_user.errors.full_messages.join(", "),
            :unprocessable_entity
          )
        end
      end
    end
  end
end
