module Api
  module V1
    class RegistrationsController < ApplicationController
      allow_unauthenticated_access only: :create

      def create
        user = User.new(registration_params)
        user.role = :customer
        user.organization = Organization.find_by(slug: "lookz-men") || Organization.find_by(slug: "carty") || Organization.first

        if user.save
          raw_token = user.generate_email_verification_token!
          CustomerMailer.email_verification(user, raw_token).deliver_later
          token = JsonWebToken.encode(user_id: user.id, auth_time: Time.current.to_i)
          render json: {
            success: true,
            token: token,
            email: user.email_address,
            phone_number: user.phone_number,
            role: user.role,
            message: "User registered successfully",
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
