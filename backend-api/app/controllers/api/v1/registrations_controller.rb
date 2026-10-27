module Api
  module V1
    class RegistrationsController < ApplicationController
      allow_unauthenticated_access only: :create

      def create
        store = Organization.current_store
        unless store&.is_active?
          return render json: { success: false, error: "Store not found or inactive" }, status: :not_found
        end

        user = User.new(registration_params)
        user.role = :customer
        user.organization = store

        if user.save
          raw_token = user.generate_email_verification_token!
          CustomerMailer.email_verification(user, raw_token).deliver_later
          token = JsonWebToken.encode(
            user_id: user.id,
            org_id: user.org_id,
            role: user.role,
            name: user.name,
            email: user.email_address,
            auth_time: Time.current.to_i
          )
          set_auth_cookie(token)
          render json: {
            success: true,
            token: token,
            email: user.email_address,
            phone_number: user.phone_number,
            role: user.role,
            message: "User registered successfully",
            user: {
              id: user.id,
              email: user.email_address,
              name: user.name,
              phone_number: user.phone_number,
              role: user.role,
              email_verified: false
            }
          }, status: :created
        else
          render json: { errors: user.errors.full_messages }, status: :unprocessable_entity
        end
      end

      private

      def registration_params
        params.require(:user).permit(:email_address, :phone_number, :password, :password_confirmation, :name)
      end
    end
  end
end
