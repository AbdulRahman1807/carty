# frozen_string_literal: true

module Api
  module V1
    # A signed-in customer's "tell me when it's back" requests for sold-out sizes. Asking twice
    # leaves one open alert.
    class StockAlertsController < ApplicationController
      include ResponseRenderingConcern

      # GET /api/v1/stock_alerts?product_id=: the sizes of a product the customer is following.
      def index
        alerts = current_user.stock_alerts.open
        alerts = alerts.where(product_id: params[:product_id]) if params[:product_id].present?
        render_success(alerts.map { |alert| serialize(alert) })
      end

      # POST /api/v1/stock_alerts { product_variant_id }
      def create
        variant = ProductVariant.joins(:product).where(products: { org_id: current_store&.id, status: "active" })
                                .find_by(id: params[:product_variant_id], is_active: true)
        return render_error("common.not_found", "Size not found", :not_found) unless variant
        return render_error("common.operation_failed", "It's in stock now", :unprocessable_entity) if variant.stock.positive?

        alert = current_user.stock_alerts.open.find_by(product_variant: variant)
        alert ||= begin
          current_user.stock_alerts.create(product: variant.product, product_variant: variant)
        rescue ActiveRecord::RecordNotUnique
          current_user.stock_alerts.open.find_by!(product_variant: variant) # a parallel request opened it
        end
        return handle_response(alert) unless alert.persisted?

        render_success(serialize(alert), nil, "We'll email you when it's back", :created)
      end

      # DELETE /api/v1/stock_alerts/:id
      def destroy
        current_user.stock_alerts.open.where(id: params[:id]).destroy_all
        render_success({ id: params[:id].to_i }, nil, "You won't be emailed about this size")
      end

      private

      def serialize(alert)
        { id: alert.id, product_id: alert.product_id, product_variant_id: alert.product_variant_id }
      end
    end
  end
end
