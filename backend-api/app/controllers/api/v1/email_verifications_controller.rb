# app/controllers/api/v1/email_verifications_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class EmailVerificationsController < ApplicationController
      allow_unauthenticated_access only: [:verify, :resend]

      # POST /api/v1/email_verification/verify
      def verify
        token = params[:token].to_s.strip
        if token.blank?
          return render_error("common.validation_error", "Verification token is required", :unprocessable_entity)
        end

        result = User.verify_email_with_token(token, Current.store&.id)
        if result[:success]
          render_success(
            {
              email: result[:user].email_address,
              email_verified: true,
              email_verified_at: result[:user].email_verified_at,
            },
            nil,
            "Email verified successfully"
          )
        else
          render_error("common.validation_error", result[:error], :unprocessable_entity)
        end
      end

      # POST /api/v1/email_verification/resend
      # Signed in: resends for the signed-in account and says if it's already verified or too soon.
      # Not signed in, with { email }: always the same answer, so it can't tell anyone whether an
      # address has an account here or whether it's verified.
      def resend
        return resend_for(current_user) if current_user

        user = User.active.find_by(org_id: Current.store&.id, email_address: params[:email].to_s.strip.downcase)
        user.with_lock { send_verification_email(user) if user.can_resend_verification? } if user && !user.email_verified?

        render_success({ sent: true }, nil, "If an account with that email exists, verification instructions have been sent.")
      end

      # GET /api/v1/email_verification/status
      def status
        unless current_user
          return render_error("common.unauthorized", "Authentication required", :unauthorized)
        end

        render_success(
          {
            email: current_user.email_address,
            email_verified: current_user.email_verified?,
            email_verified_at: current_user.email_verified_at,
          },
          nil,
          "Email verification status retrieved"
        )
      end

      private

      def resend_for(user)
        return render_success({ verified: true }, nil, "Email is already verified.") if user.email_verified?

        sent = user.with_lock { user.can_resend_verification? && send_verification_email(user) }
        unless sent
          return render_error("common.rate_limit", "Please wait before requesting another verification email.", :too_many_requests)
        end

        render_success({ sent: true }, nil, "Verification instructions have been sent to your email address.")
      end

      def send_verification_email(user)
        CustomerMailer.email_verification(user, user.generate_email_verification_token!).deliver_later
        true
      end
    end
  end
end
