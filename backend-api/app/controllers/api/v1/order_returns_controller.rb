# app/controllers/api/v1/order_returns_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class OrderReturnsController < ApplicationController
      include Paginatable
      include Authorization
      include ResponseRenderingConcern

      before_action :set_order_return, only: [:show, :approve, :reject, :receive]

      # GET /api/v1/order_returns
      def index
        if current_user.store_team?
          scope = OrderReturn.where(org_id: current_user.org_id)
                             .includes(:user, :actioned_by, :received_by, order_return_items: { order_item: :product })
                             .recent_first

          scope = scope.where(status: params[:status]) if params[:status].present?

          returns = paginate(scope)

          render_success(
            {
              data: OrderReturnBlueprint.render_as_json(returns, view: :admin),
              meta: {
                current_page: returns.current_page,
                per_page: returns.per_page,
                total_pages: returns.total_pages,
                total_count: returns.total_entries
              }
            }
          )
        else
          scope = OrderReturn.where(user_id: current_user.id)
                             .includes(order_return_items: { order_item: :product })
                             .recent_first

          scope = scope.where(status: params[:status]) if params[:status].present?

          returns = paginate(scope)

          render_success(
            {
              data: OrderReturnBlueprint.render_as_json(returns, view: :customer),
              meta: {
                current_page: returns.current_page,
                per_page: returns.per_page,
                total_pages: returns.total_pages,
                total_count: returns.total_entries
              }
            }
          )
        end
      end

      # GET /api/v1/order_returns/:id
      def show
        unless (current_user.store_team? && @order_return.org_id == current_user.org_id) || @order_return.user_id == current_user.id
          return render_error("common.forbidden", "Not authorized to view this return", :forbidden)
        end

        view_mode = current_user.store_team? ? :admin : :customer
        render_success(OrderReturnBlueprint.render_as_json(@order_return, view: view_mode))
      end

      # POST /api/v1/order_returns
      def create
        order_id = params[:order_id].presence || params.dig(:order_return, :order_id)
        order = Order.where(org_id: current_user.org_id).find_by(id: order_id)
        return render_error("common.not_found", "Order not found", :not_found) unless order

        unless order.user_id == current_user.id
          return render_error("common.forbidden", "Not authorized to return this order", :forbidden)
        end

        reason = params[:reason].presence || params.dig(:order_return, :reason)
        items_payload = params[:items].presence || params.dig(:order_return, :items)
        notes = params[:notes].presence || params.dig(:order_return, :notes)

        begin
          ret = OrderReturnService.request_return!(
            order: order,
            user: current_user,
            reason: reason,
            items_payload: items_payload,
            notes: notes
          )
          render_success(OrderReturnBlueprint.render_as_json(ret, view: :customer), "return_requested", nil, :created)
        rescue OrderReturnService::ReturnError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end
      end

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
          result = OrderReturnService.receive_and_complete!(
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
