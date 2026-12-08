module Api
  module V1
    class RegistrationsController < ApplicationController
      allow_unauthenticated_access only: :create

      def create
        store = Organization.current_store
        unless store&.is_active?
          return render_error("common.not_found", "Store not found or inactive")
        end

        user = User.new(registration_params)
        user.role = :customer
        user.organization = store

        if user.save
          raw_token = user.generate_email_verification_token!
          CustomerMailer.email_verification(user, raw_token).deliver_later
          render_success(session_payload(user, start_user_session!(user)), "common.register_success")
        else
          render_record(user)
        end
      end

      private

      def registration_params
        params.expect(user: [:email_address, :phone_number, :password, :password_confirmation, :name])
      end
    end
  end
end
