module Api
  module V1
    class SessionsController < ApplicationController
      allow_unauthenticated_access only: %i[ new create refresh ]
      rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_url, alert: "Try again later." }

      def new
      end

      def create
        return unless authenticate_user
        generate_token_response
      end

      def destroy
        handle_response(success: true, message: "Logged out successfully")
      end

      def refresh
        token = request.headers["Authorization"]&.split(" ")&.last
        return render_unauthorized("Token missing") unless token

        decoded = JsonWebToken.decode_for_refresh(token)
        return render_unauthorized("Invalid token format") unless decoded

        @user = User.find_by(id: decoded[:user_id])
        return render_unauthorized("User not found") unless @user
        return render_unauthorized("Account has been deleted") if @user.deleted?

        if @user.password_changed_at.present? && decoded[:auth_time].to_i < @user.password_changed_at.to_i
          return render_unauthorized("Session revoked due to password change, please log in again")
        end

        auth_time = decoded[:auth_time]
        if JsonWebToken.session_expired?(auth_time)
          return render_unauthorized("Session expired, please log in again")
        end

        @hospital_id = decoded[:hospital_id] if decoded[:role] == "doctor"

        generate_token_response(auth_time: auth_time.to_i)
      end

      private

      def authenticate_user
        identifier = params[:identifier] || params[:email_address] || params[:email] || params[:phone]
        normalized_phone = identifier.to_s.gsub(/\D/, "")

        @user = User.find_by(email_address: identifier.to_s.strip.downcase)
        @user ||= User.find_by(phone_number: normalized_phone) if normalized_phone.present?

        if @user.nil?
          handle_response(success: false, error: "User not found", status: :not_found)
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

      def render_unauthorized(message)
        handle_response(success: false, error: message, status: :unauthorized)
      end

      def token_payload(auth_time: Time.current.to_i)
        payload = {
          user_id: @user.id,
          auth_time: auth_time.to_i,
          exp: 24.hours.from_now.to_i,
        }
        payload[:hospital_id] = @hospital_id if @hospital_id.present?
        payload
      end

      def generate_token_response(auth_time: Time.current.to_i)
        token = JsonWebToken.encode(token_payload(auth_time: auth_time))
        handle_response(success: true, data: { token: token })
      end
    end
  end
end
