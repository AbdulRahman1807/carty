# app/controllers/api/v1/admin/refunds_controller.rb
# frozen_string_literal: true

module Api
  module V1
    module Admin
      class RefundsController < ApplicationController
        include Authorization
        include Paginatable

        before_action :require_owner!
        before_action :set_refund_operation, only: [:reconcile, :mark_failed]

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

        # POST /api/v1/admin/refunds/:id/mark_failed
        # For a refund Razorpay never confirmed, once the owner has checked the Razorpay dashboard
        # (RefundService.mark_failed_by_owner!): its amount becomes free to refund again.
        def mark_failed
          result = RefundService.mark_failed_by_owner!(@refund_operation, actor: current_user)
          return render_error("common.operation_failed", result[:error], result[:status_code]) unless result[:success]

          render_success(RefundOperationBlueprint.render_as_json(@refund_operation.reload), "common.success", "Refund marked failed")
        end

        private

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
