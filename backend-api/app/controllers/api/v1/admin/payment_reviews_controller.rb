# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Payments an operator must act on: duplicate payments awaiting refund, and payments
      # flagged for manual review or with a financial discrepancy. Refund a duplicate with
      # POST /api/v1/payments/refund (payment_id + Idempotency-Key); a fully refunded
      # duplicate drops off this list automatically.
      class PaymentReviewsController < ApplicationController
        include Authorization
        include ResponseRenderingConcern
        include Paginatable

        before_action :authorize_admin!

        # GET /api/v1/admin/payment_reviews?kind=duplicate|manual_review|discrepancy
        def index
          scope = Payment.joins(:order).where(orders: { org_id: current_user.org_id }).includes(:order).order(created_at: :desc)
          scope = case params[:kind]
                  when "duplicate" then scope.duplicates.where(requires_manual_review: true)
                  when "manual_review" then scope.where(requires_manual_review: true)
                  when "discrepancy" then scope.where(financial_discrepancy: true)
                  else scope.where("payments.requires_manual_review = TRUE OR payments.financial_discrepancy = TRUE")
                  end

          payments = paginate(scope)
          render_success(
            {
              data: payments.map { |p| review_json(p) },
              meta: pagination_meta(payments),
            }
          )
        end

        private

        def authorize_admin!
          return if current_user.present? && current_user.admin?

          render json: { success: false, error: "Forbidden: Admin privileges required" }, status: :forbidden
        end

        def review_json(payment)
          {
            payment_id: payment.id,
            order_id: payment.order_id,
            order_number: payment.order.order_number,
            amount: payment.amount.to_f,
            currency: payment.currency,
            status: payment.status,
            gateway_payment_id: payment.gateway_payment_id,
            duplicate_of_payment_id: payment.duplicate_of_payment_id,
            requires_manual_review: payment.requires_manual_review,
            financial_discrepancy: payment.financial_discrepancy,
            review_reason: payment.gateway_response.to_h["review_reason"],
            refundable_amount: payment.remaining_refundable_amount.to_f,
            created_at: payment.created_at,
          }
        end
      end
    end
  end
end
