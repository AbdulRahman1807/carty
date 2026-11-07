# app/controllers/api/v1/admin/refunds_controller.rb
# frozen_string_literal: true

module Api
  module V1
    module Admin
      class RefundsController < ApplicationController
        include Authorization
        include ResponseRenderingConcern
        include Paginatable

        before_action :authorize_admin!
        before_action :set_refund_operation, only: [:reconcile]

        # GET /api/v1/admin/refunds
        def index
          scope = RefundOperation.joins(payment: :order)
                                 .where(orders: { org_id: current_user.org_id })
                                 .includes(payment: :order)
                                 .order(created_at: :desc)

          scope = scope.where(status: params[:status]) if params[:status].present?

          if params[:financial_discrepancy].present?
            discrepancy_val = ActiveModel::Type::Boolean.new.cast(params[:financial_discrepancy])
            scope = scope.where(financial_discrepancy: discrepancy_val)
          end

          if params[:requires_manual_review].present?
            review_val = ActiveModel::Type::Boolean.new.cast(params[:requires_manual_review])
            scope = scope.where(requires_manual_review: review_val)
          end

          if params[:payment_id].present?
            scope = scope.where(payment_id: params[:payment_id])
          end

          if params[:order_number].present?
            scope = scope.where(orders: { order_number: params[:order_number] })
          end

          refunds = paginate(scope)

          render_success(
            {
              data: RefundOperationBlueprint.render_as_json(refunds),
              meta: pagination_meta(refunds),
            }
          )
        end

        # POST /api/v1/admin/refunds/:id/reconcile
        def reconcile
          RefundReconciliationJob.perform_later(@refund_operation.id)

          render_success(
            RefundOperationBlueprint.render_as_json(@refund_operation),
            "common.success",
            "Reconciliation initiated for refund operation ##{@refund_operation.id}",
            :accepted
          )
        end

        private

        def authorize_admin!
          unless current_user.present? && current_user.admin?
            render json: { success: false, error: "Forbidden: Admin privileges required" }, status: :forbidden
          end
        end

        def set_refund_operation
          @refund_operation = RefundOperation.joins(payment: :order)
                                             .where(orders: { org_id: current_user.org_id })
                                             .find_by(id: params[:id])

          unless @refund_operation
            render_error("common.not_found", "Refund operation not found", :not_found)
          end
        end
      end
    end
  end
end
