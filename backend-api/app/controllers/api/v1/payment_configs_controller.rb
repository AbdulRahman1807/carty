# frozen_string_literal: true

# app/controllers/api/v1/payment_configs_controller.rb
# Admin-only management of store payment gateway credentials.
module Api
  module V1
    class PaymentConfigsController < ApplicationController
      include ResponseRenderingConcern

      before_action :require_admin!
      before_action :require_email_verified!, only: %i[create destroy]

      # GET /api/v1/payment_config
      def show
        store = resolve_target_store
        config = store.active_payment_config

        if config
          render_success(config.as_json)
        else
          render_success({ configured: false, provider: "razorpay" })
        end
      end

      # POST /api/v1/payment_config
      # Sets or atomically rotates store credentials
      def create
        store = resolve_target_store
        key_id = params[:key_id].to_s.strip
        key_secret = params[:key_secret].to_s.strip
        webhook_secret = params[:webhook_secret].to_s.strip
        environment = params[:environment].presence || "production"

        if key_id.blank? || key_secret.blank? || webhook_secret.blank?
          return render_error("payment_configs.validation_error", "Key ID, Key Secret, and Webhook Secret are required", :bad_request)
        end

        # Prevent live payment processing without statutory merchant legal disclosures
        is_live = (environment == "production" && !key_id.start_with?("rzp_test_")) || key_id.start_with?("rzp_live_")
        if is_live && !store.legal_disclosures_configured?
          return render_error(
            "payment_configs.legal_disclosures_required",
            "Merchant legal disclosures (legal entity name, registered address, and grievance officer) must be configured in Storefront Settings before enabling live payment processing",
            :unprocessable_entity
          )
        end

        config = StorePaymentConfig.rotate!(
          organization: store,
          provider: "razorpay",
          key_id: key_id,
          key_secret: key_secret,
          webhook_secret: webhook_secret,
          environment: environment
        )

        render_success(config.as_json, "payment_configs.updated", nil, :created)
      rescue ActiveRecord::RecordInvalid => e
        render_error("common.validation_error", e.record.errors.full_messages.join(", "), :unprocessable_entity)
      end

      # DELETE /api/v1/payment_config
      # Immediately revokes active credentials, disabling checkout for this store
      def destroy
        store = resolve_target_store
        config = store.active_payment_config

        if config
          config.revoke!
          render_success({ revoked: true }, "payment_configs.revoked")
        else
          render_error("common.not_found", "No active payment configuration found", :not_found)
        end
      end

      private

      def resolve_target_store
        current_user&.organization || Current.store || Organization.current_store
      end
      alias_method :resolve_target_org, :resolve_target_store

      def require_admin!
        unless current_user&.admin?
          return render_error("common.forbidden", "Only store administrators can manage payment credentials", :forbidden)
        end
      end

      def require_email_verified!
        unless current_user.email_verified?
          return render_error("common.forbidden", "Email verification required before configuring payment credentials", :forbidden)
        end
      end
    end
  end
end
