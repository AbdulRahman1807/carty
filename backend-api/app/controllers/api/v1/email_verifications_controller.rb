# app/controllers/api/v1/email_verifications_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class EmailVerificationsController < ApplicationController
      include ResponseRenderingConcern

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
              email_verified_at: result[:user].email_verified_at
            },
            nil,
            "Email verified successfully"
          )
        else
          render_error("common.validation_error", result[:error], :unprocessable_entity)
        end
      end

      # POST /api/v1/email_verification/resend
      def resend
        email = params[:email].to_s.strip.downcase
        scope = User.active
        user = if email.present?
                 scope.find_by(email_address: email)
               else
                 current_user
               end

        # Avoid account enumeration: always return success even if user not found or deleted
        if user.nil? || user.deleted?
          return render_success(
            { sent: true },
            nil,
            "If an account with that email exists, verification instructions have been sent."
          )
        end

        if user.email_verified?
          return render_success(
            { verified: true },
            nil,
            "Email is already verified."
          )
        end

        user.with_lock do
          unless user.can_resend_verification?
            return render_error(
              "common.rate_limit",
              "Please wait before requesting another verification email.",
              :too_many_requests
            )
          end

          raw_token = user.generate_email_verification_token!
          CustomerMailer.email_verification(user, raw_token).deliver_later
        end

        render_success(
          { sent: true },
          nil,
          "Verification instructions have been sent to your email address."
        )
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
            email_verified_at: current_user.email_verified_at
          },
          nil,
          "Email verification status retrieved"
        )
      end
    end
  end
end
