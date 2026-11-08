module Api
  module V1
    class SessionsController < ApplicationController
      allow_unauthenticated_access only: %i[ new create refresh destroy ]
      rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_url, alert: "Try again later." }

      def new
      end

      def create
        return unless authenticate_user
        generate_token_response
      end

      def destroy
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

        if @user.admin? && Time.current.to_i > (auth_time.to_i + 4.hours.to_i)
          clear_auth_cookie
          return render_unauthorized("Admin session expired, please log in again")
        end

        # Invalidate if role has changed
        if decoded[:role].present? && decoded[:role].to_s != @user.role.to_s
          clear_auth_cookie
          return render_unauthorized("Session revoked due to privilege change, please log in again")
        end

        @hospital_id = decoded[:hospital_id] if decoded[:role] == "doctor"

        generate_token_response(auth_time: auth_time.to_i)
      end

      private

      def authenticate_user
        identifier = params[:identifier] || params[:email_address] || params[:email] || params[:phone]
        normalized_phone = identifier.to_s.gsub(/\D/, "")
        normalized_email = identifier.to_s.strip.downcase

        scope = User.active
        if Current.store.present?
          @user = scope.find_by(org_id: Current.store.id, email_address: normalized_email)
          @user ||= scope.find_by(org_id: Current.store.id, phone_number: normalized_phone) if normalized_phone.present?
        end
        @user ||= scope.find_by(email_address: normalized_email)
        @user ||= scope.find_by(phone_number: normalized_phone) if normalized_phone.present?

        if @user.nil?
          handle_response(success: false, error: "Invalid email or password", status: :unauthorized)
          return false
        end

        if @user.deleted?
          handle_response(success: false, error: "Account has been deleted", status: :unauthorized)
          return false
        end

        unless @user.authenticate(params[:password])
          handle_response(success: false, error: "Invalid email or password", status: :unauthorized)
          return false
        end

        true
      end

      def render_unauthorized(message = "Authentication required")
        handle_response(success: false, error: message, status: :unauthorized)
      end

      def token_payload(auth_time: Time.current.to_i)
        is_admin = @user.admin?
        payload = {
          user_id: @user.id,
          org_id: @user.org_id,
          role: @user.role,
          name: @user.name,
          email: @user.email_address,
          auth_time: auth_time.to_i,
          exp: (is_admin ? 4.hours.from_now.to_i : 24.hours.from_now.to_i),
        }
        payload[:hospital_id] = @hospital_id if @hospital_id.present?
        payload
      end

      def generate_token_response(auth_time: Time.current.to_i)
        is_admin = @user.admin?
        exp_duration = is_admin ? 4.hours : 24.hours
        token = JsonWebToken.encode(token_payload(auth_time: auth_time), exp_duration.from_now)
        cookie_exp = is_admin ? nil : 24.hours.from_now
        set_auth_cookie(token, expires: cookie_exp)
        handle_response(success: true, data: {
          token: token,
          user: {
            id: @user.id,
            email: @user.email_address,
            name: @user.name,
            phone_number: @user.phone_number,
            role: @user.role,
            email_verified: @user.email_verified?
          }
        })
      end
    end
  end
end
