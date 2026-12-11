# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Reconciliation anomalies the owner hasn't resolved yet (ReconciliationAnomalyRecorder), and
      # marking one resolved. An anomaly belongs to the store of either payment it names. Both
      # records are append-only: resolving writes a ReconciliationAnomalyResolution.
      class ReconciliationAnomaliesController < ApplicationController
        include Authorization
        include Paginatable

        before_action :require_owner!

        # GET /api/v1/admin/reconciliation_anomalies
        def index
          anomalies = paginate(store_anomalies.where.not(id: ReconciliationAnomalyResolution.select(:reconciliation_anomaly_id))
                                              .includes(existing_payment: :order, conflicting_payment: :order)
                                              .order(created_at: :desc))
          render_success({ data: anomalies.map { |anomaly| anomaly_json(anomaly) }, meta: pagination_meta(anomalies) })
        end

        # POST /api/v1/admin/reconciliation_anomalies/:id/resolve { resolution_action, notes }
        def resolve
          anomaly = store_anomalies.find_by(id: params[:id])
          return render_error("common.not_found", "Anomaly not found", :not_found) unless anomaly

          action = params[:resolution_action].to_s
          notes = params[:notes].to_s.strip
          unless ReconciliationAnomalyResolution::ACTIONS.include?(action) && notes.present?
            return render_error("common.validation_error", "Choose what was done and add a note.", :unprocessable_content)
          end

          resolution = anomaly.with_lock do
            next if anomaly.reconciliation_anomaly_resolutions.exists?

            anomaly.reconciliation_anomaly_resolutions.create!(admin_user: current_user, resolution_action: action, notes: notes)
          end
          return render_error("common.operation_failed", "This anomaly was already resolved.", :conflict) unless resolution

          render_success({ id: anomaly.id, resolution_action: action }, "common.updated")
        end

        private

        def store_anomalies
          payments = Payment.joins(:order).where(orders: { org_id: current_user.org_id }).select(:id)
          ReconciliationAnomaly.where(existing_payment_id: payments).or(ReconciliationAnomaly.where(conflicting_payment_id: payments))
        end

        def anomaly_json(anomaly)
          orders = [anomaly.conflicting_payment&.order, anomaly.existing_payment&.order].compact.uniq
          {
            id: anomaly.id,
            anomaly_type: anomaly.anomaly_type,
            reason: anomaly.reason,
            gateway_refund_id: anomaly.gateway_refund_id,
            orders: orders.map { |order| { id: order.id, order_number: order.order_number } },
            created_at: anomaly.created_at,
          }
        end
      end
    end
  end
end
