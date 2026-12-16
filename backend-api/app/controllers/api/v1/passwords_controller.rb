module Api
  module V1
    class PasswordsController < ApplicationController
      allow_unauthenticated_access

      def create
        email = params[:email].to_s.strip.downcase
        # The shared guest-checkout account is not a person's: no reset email for it.
        scope = User.active.without_guest_checkout
        if (user = scope.find_by(email_address: email))
          PasswordsMailer.reset(user).deliver_later
        end
        # Always return success to prevent email enumeration
        render_success(nil, nil, "Password reset instructions sent (if user with that email address exists).")
      end

      def update
        token = text_param(:token)
        user = User.find_by_token_for(:password_reset, token) if token

        if user.nil? || user.deleted?
          # Not found, as for a dead invitation link: the page then offers to send a new one.
          return render_error("common.not_found", "Invalid or expired reset token", :not_found)
        end
        # has_secure_password ignores a blank password on update, which would save nothing and
        # still answer success (and sign the person out everywhere).
        password = text_param(:password)
        if password.blank?
          return render_error("common.validation_error", "Choose a new password", :unprocessable_entity)
        end

        if user.update(password: password, password_confirmation: text_param(:password_confirmation), password_changed_at: Time.current)
          UserSession.revoke_all_for!(user)
          # An invited team member who resets their password has proved they read that inbox.
          TeamMembershipService.complete_invitation!(user)
          render_success(nil, nil, "Password has been reset successfully.")
        else
          render_record(user)
        end
      end
    end
  end
end
