# app/controllers/api/v1/payments_controller.rb
module Api
  module V1
    # Online payment through Razorpay. This is only the HTTP side: who may call, the request's
    # parameters, and the answer. The work is in GatewayOrderCreation, CheckoutVerification,
    # RazorpayWebhookProcessor and RefundService.
    class PaymentsController < ApplicationController
      include OrderAccessControl

      allow_unauthenticated_access only: [:create_order, :verify, :webhook]

      # POST /api/v1/payments/create_order
      # Opens a Razorpay order for an order awaiting payment, or returns the one already open.
      def create_order
        order = find_order
        return render_error("common.not_found", "Order not found", :not_found) unless order
        return unless authorize_order_access!(order)

        gateway = RazorpayGateway.for_store(order.organization)
        unless gateway&.configured?
          return render_error("payments.merchant_gateway_not_configured", "Payment gateway is not configured for this store", :unprocessable_entity)
        end

        render_payment_result(GatewayOrderCreation.call(order: order, gateway: gateway))
      end

      # POST /api/v1/payments/verify
      # The customer's browser reports a finished payment; confirm it and the order.
      def verify
        razorpay_order_id = params[:razorpay_order_id]
        razorpay_payment_id = params[:razorpay_payment_id]
        razorpay_signature = params[:razorpay_signature]

        if razorpay_order_id.blank? || razorpay_payment_id.blank? || razorpay_signature.blank?
          return render_error("payments.missing_params", "Missing verification parameters", :bad_request)
        end

        payment = Payment.find_by(payment_reference: razorpay_order_id)
        return render_error("payments.not_found", "Payment record not found", :not_found) unless payment
        return unless authorize_order_access!(payment.order)

        gateway = RazorpayGateway.for_store(payment.order.organization)
        unless gateway
          return render_error("payments.merchant_gateway_not_configured")
        end

        render_payment_result(
          CheckoutVerification.call(
            payment: payment,
            gateway: gateway,
            razorpay_order_id: razorpay_order_id,
            razorpay_payment_id: razorpay_payment_id,
            razorpay_signature: razorpay_signature,
            claimed: { order_id: params[:order_id], order_number: params[:order_number], amount: params[:amount], currency: params[:currency] }
          )
        )
      end

      # POST /api/v1/payments/webhook
      # Razorpay's authoritative payment signal, authenticated against the RAW request body.
      #
      # Answers with bare `{ status: }` / `{ error: }` bodies, not the render_success envelope:
      # Razorpay only reads the HTTP status, and the bodies are what the webhook logs and tests match.
      def webhook
        raw_body = request.raw_post
        return render json: { error: "Invalid webhook signature" }, status: :unauthorized unless valid_webhook_signature?(raw_body)

        event = RazorpayWebhookEvent.parse(raw_body, fallback_id: request.headers["X-Razorpay-Event-Id"])
        render json: RazorpayWebhookProcessor.call(event).body, status: :ok
      rescue StandardError => e
        # The processor's transaction has rolled back, so the event is not recorded as handled and Razorpay retries it.
        Rails.logger.error("[PaymentsController#webhook] Processing error: #{e.message}")
        Rails.error.report(e, handled: true, context: { webhook_event_id: event&.id })
        render json: { error: "Webhook processing error" }, status: :internal_server_error
      end

      # POST /api/v1/payments/refund
      # The store owner refunds a payment, in full or in part. Idempotent per idempotency key.
      def refund
        # The order's store is checked below, once the payment is found.
        unless current_user&.owner?
          return render_error("common.forbidden", "Only the store owner can issue refunds", :forbidden)
        end

        # Some payments (cash on delivery) have no reference, so a request naming nothing must
        # not be allowed to match one of them.
        if params[:payment_id].blank? && params[:razorpay_order_id].blank?
          return render_error("common.validation_error", "Name the payment to refund: payment_id or razorpay_order_id", :bad_request)
        end

        payment = Payment.find_by(id: params[:payment_id].presence) ||
                  (Payment.find_by(payment_reference: params[:razorpay_order_id]) if params[:razorpay_order_id].is_a?(String) && params[:razorpay_order_id].present?)
        return render_error("payments.not_found", "Payment record not found", :not_found) unless payment

        order = payment.order
        return render_error("common.forbidden", "Not authorized for this store", :forbidden) unless order.org_id == current_user.org_id

        begin
          amount = requested_refund_amount(payment)
        rescue ArgumentError
          return render_error("common.validation_error", "amount_paise must be a whole number of paise", :unprocessable_entity)
        end

        # A key is required so that a retried request can't refund twice.
        idempotency_key = refund_idempotency_key
        if idempotency_key.blank?
          return render_error(
            "common.operation_failed",
            "Idempotency-Key header or idempotency_key parameter is required to initiate a refund",
            :bad_request
          )
        end

        unless RefundOperation.valid_idempotency_key?(idempotency_key)
          return render_error(
            "common.validation_error",
            "Idempotency key must be between 10 and 128 characters and contain only alphanumeric, dash, underscore, colon, or dot characters",
            :unprocessable_entity
          )
        end

        result = RefundService.issue(
          payment: payment, amount: amount, idempotency_key: idempotency_key, actor: current_user,
          reason: params[:reason], refund_method: params[:refund_method], reference: params[:refund_reference], log_activity: true
        )

        if result[:success]
          refund_operation = result[:refund_operation]
          render_success(
            {
              payment_id: payment.id,
              order_id: order.id,
              order_status: order.status,
              payment_status: payment.reload.status,
              refund_id: refund_operation.gateway_refund_id,
              idempotency_key: refund_operation.idempotency_key,
              status: refund_operation.status,
              operation_status: refund_operation.status,
              is_reused: result[:is_reused],
            },
            "common.success",
            result[:status] == "pending" ? "accepted" : "Refund processed successfully",
            result[:status_code] || (result[:status] == "pending" ? :accepted : :ok)
          )
        else
          render_error("common.operation_failed", result[:error], result[:status_code])
        end
      end

      private

      def render_payment_result(result)
        if result.success?
          render_success(result.data, result.key, result.message, result.status)
        else
          render_error(result.key, result.message, result.status)
        end
      end

      def valid_webhook_signature?(raw_body)
        signature = request.headers["X-Razorpay-Signature"]
        return false if signature.blank?

        gateway = RazorpayGateway.for_store(Organization.current_store)
        gateway&.verify_webhook_signature(raw_body: raw_body, signature: signature) || false
      end

      # The refund amount asked for: amount_paise (whole paise), amount (rupees), or else the
      # whole payment. Raises ArgumentError for amount_paise that isn't a whole number.
      def requested_refund_amount(payment)
        if params[:amount_paise].present?
          Inr.from_paise(params[:amount_paise])
        elsif params[:amount].present?
          params[:amount].to_d.round(2) # rubocop:disable Rails/StrongParametersExpect -- optional; the whole payment when absent
        else
          payment.amount
        end
      end

      def refund_idempotency_key
        params[:idempotency_key].presence ||
          request.headers["Idempotency-Key"].presence ||
          request.headers["X-Idempotency-Key"].presence
      end

      def find_order
        target_org = current_user&.organization || Current.store || Organization.current_store
        return nil unless target_org

        scope = Order.where(org_id: target_org.id)

        if params[:order_id].present?
          scope.find_by(id: params[:order_id])
        elsif params[:order_number].present?
          scope.find_by(order_number: params[:order_number])
        end
      end
    end
  end
end
