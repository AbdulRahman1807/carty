# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Read-only view of the payment gateway for the admin panel. Razorpay credentials are
      # deployment configuration (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET / RAZORPAY_WEBHOOK_SECRET)
      # and cannot be viewed or changed here: a compromised admin login must not be able to
      # redirect customer payments to another Razorpay account. Never returns any secret.
      class PaymentStatusController < ApplicationController
        include Authorization
        include ResponseRenderingConcern

        before_action :authorize_admin!

        WEBHOOK_PATH = "/api/v1/payments/webhook"
        WEBHOOK_EVENTS = %w[payment.authorized payment.captured payment.failed order.paid refund.processed refund.failed].freeze

        # GET /api/v1/admin/payment_status
        def show
          gateway = RazorpayGateway.from_env
          configured = gateway&.configured? || false
          last_event = PaymentEvent.joins(payment: :order).where(orders: { org_id: current_user.org_id })
                                   .order(created_at: :desc).first

          render_success(
            {
              provider: "razorpay",
              configured: configured,
              mode: configured ? gateway.mode : nil,
              key_id_hint: configured ? gateway.key_id_hint : nil,
              webhook_secret_configured: gateway&.webhook_configured? || false,
              webhook_path: WEBHOOK_PATH,
              webhook_events: WEBHOOK_EVENTS,
              last_webhook: last_event && {
                received_at: last_event.created_at,
                event_type: last_event.event_type,
                status: last_event.status,
              },
              env_vars: RazorpayGateway::ENV_KEYS,
              warnings: warnings(gateway, configured),
            },
            nil,
            "Payment gateway status"
          )
        end

        private

        def authorize_admin!
          return if current_user.present? && current_user.admin?

          render json: { success: false, error: "Forbidden: Admin privileges required" }, status: :forbidden
        end

        def warnings(gateway, configured)
          list = []
          unless configured
            list << { code: "not_configured", message: "Razorpay keys are not set on this server, so customers cannot pay. Set RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET in the deployment configuration." }
            return list
          end
          unless gateway.webhook_configured?
            list << { code: "webhook_secret_missing", message: "RAZORPAY_WEBHOOK_SECRET is not set, so Razorpay webhooks are rejected. Payments still confirm at checkout, but late captures, failures and refunds are not picked up automatically." }
          end
          if Rails.env.production? && gateway.test_mode?
            list << { code: "test_mode_in_production", message: "This store is using Razorpay TEST keys: no real money is collected." }
          end
          if gateway.mode == "live" && !current_user.organization&.legal_disclosures_configured?
            list << { code: "legal_disclosures_missing", message: "Live payments are on, but the store's legal disclosures (legal entity, registered address, grievance officer) are incomplete." }
          end
          list
        end
      end
    end
  end
end
