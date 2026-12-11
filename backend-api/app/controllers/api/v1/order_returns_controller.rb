# app/controllers/api/v1/order_returns_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class OrderReturnsController < ApplicationController
      include Authorization

      before_action :set_order_return, only: [:approve, :reject, :receive]

      # PATCH /api/v1/order_returns/:id/approve
      def approve
        notes = params[:notes].presence || params.dig(:order_return, :notes)

        begin
          ret = OrderReturnService.approve!(order_return: @order_return, admin: current_user, notes: notes)
          render_success(OrderReturnBlueprint.render_as_json(ret.reload, view: :admin), "return_approved")
        rescue OrderReturnService::ReturnError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # PATCH /api/v1/order_returns/:id/reject
      def reject
        reason = params[:reason].presence || params[:notes].presence || params.dig(:order_return, :reason)

        begin
          ret = OrderReturnService.reject!(order_return: @order_return, admin: current_user, reason: reason)
          render_success(OrderReturnBlueprint.render_as_json(ret.reload, view: :admin), "return_rejected")
        rescue OrderReturnService::ReturnError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      # PATCH /api/v1/order_returns/:id/receive
      def receive
        restock = params[:restock].nil? ? true : ActiveModel::Type::Boolean.new.cast(params[:restock])
        refund_amount = params[:refund_amount].presence || params.dig(:order_return, :refund_amount)
        notes = params[:notes].presence || params.dig(:order_return, :notes)

        begin
          OrderReturnService.receive_and_complete!(
            order_return: @order_return,
            admin: current_user,
            restock: restock,
            refund_amount: refund_amount,
            notes: notes,
            # How the team refunded an order paid in cash on delivery (Razorpay can't).
            refund_method: params[:refund_method].presence,
            refund_reference: params[:refund_reference].presence
          )
          render_success(OrderReturnBlueprint.render_as_json(@order_return.reload, view: :admin), "return_completed")
        rescue OrderReturnService::ReturnError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

      private

      def set_order_return
        target_org_id = current_user&.org_id || Current.store&.id || Organization.current_store&.id
        scope = target_org_id ? OrderReturn.where(org_id: target_org_id) : OrderReturn.all
        @order_return = scope.find_by(id: params[:id])
        unless @order_return
          render_error("common.not_found", "Order return not found", :not_found)
        end
      end
    end
  end
end
