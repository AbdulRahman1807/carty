module Api
  module V1
    class SessionsController < ApplicationController
      allow_unauthenticated_access only: %i[ create refresh destroy ]
      rate_limit to: 10, within: 3.minutes, only: :create,
                 with: -> { handle_response(success: false, error: "Too many login attempts. Please try again later.", status: :too_many_requests) }

      def create
        return unless authenticate_user
        generate_token_response(start_user_session!(@user))
      end

      # Revokes the server-side session behind the presented token (even if the access
      # token itself has expired) so it can no longer be used or refreshed.
      def destroy
        if (token = bearer_token) && (payload = JsonWebToken.decode_for_refresh(token))
          UserSession.revoke_for_token!(payload)
        end
        clear_auth_cookie
        handle_response(success: true, message: "Logged out successfully")
      end

      def refresh
        token = bearer_token
        return render_unauthorized("Token missing") unless token

        decoded = JsonWebToken.decode_for_refresh(token)
        return render_unauthorized("Invalid token format") unless decoded

        @user = User.find_by(id: decoded[:user_id])
        return render_unauthorized("User not found") unless @user
        return render_unauthorized("Account has been deleted") if @user.deleted?

        if @user.password_changed_at.present? && decoded[:auth_time].to_i < @user.password_changed_at.to_i
          clear_auth_cookie
          return render_unauthorized("Session revoked due to password change, please log in again")
        end

        auth_time = decoded[:auth_time]
        if JsonWebToken.session_expired?(auth_time)
          clear_auth_cookie
          return render_unauthorized("Session expired, please log in again")
        end

        if @user.store_team? && Time.current.to_i > (auth_time.to_i + UserSession::ADMIN_ACCESS_TTL.to_i)
          clear_auth_cookie
          return render_unauthorized("Admin session expired, please log in again")
        end

        # Invalidate if role has changed
        if decoded[:role].present? && decoded[:role].to_s != @user.role.to_s
          clear_auth_cookie
          return render_unauthorized("Session revoked due to privilege change, please log in again")
        end

        begin
          new_token = UserSession.refresh!(decoded)
        rescue UserSession::ReuseDetected => e
          Rails.logger.warn("[Auth] #{e.message} (user #{@user.id}, ip #{request.remote_ip})")
          clear_auth_cookie
          return render_unauthorized("Session has been revoked for security reasons, please log in again")
        end

        unless new_token
          clear_auth_cookie
          return render_unauthorized("Session has been revoked, please log in again")
        end

        set_auth_cookie(new_token, expires: @user.store_team? ? nil : UserSession::CUSTOMER_ACCESS_TTL.from_now)
        generate_token_response(new_token)
      end

      private

      def authenticate_user
        identifier = params[:identifier] || params[:email_address] || params[:email] || params[:phone]
        normalized_phone = PhoneNumber.normalize(identifier)
        normalized_email = identifier.to_s.strip.downcase

        @user = user_for_sign_in(normalized_email, normalized_phone)

        if @user.nil? || !@user.authenticate(params[:password])
          handle_response(success: false, error: "Invalid email or password", status: :unauthorized)
          return false
        end

        true
      end

      # The active user signing in by email or phone: this store's first, then any store's.
      def user_for_sign_in(email, phone)
        scope = User.active
        if Current.store.present?
          in_store = scope.where(org_id: Current.store.id)
          user = in_store.find_by(email_address: email) || (in_store.find_by(phone_number: phone) if phone.present?)
          return user if user
        end
        scope.find_by(email_address: email) || (scope.find_by(phone_number: phone) if phone.present?)
      end

      def render_unauthorized(message = "Authentication required")
        handle_response(success: false, error: message, status: :unauthorized)
      end

      def generate_token_response(token)
        handle_response(success: true, data: {
          token: token,
          user: {
            id: @user.id,
            email: @user.email_address,
            name: @user.name,
            phone_number: @user.phone_number,
            role: @user.role,
            email_verified: @user.email_verified?,
          },
        })
      end
    end
  end
end
