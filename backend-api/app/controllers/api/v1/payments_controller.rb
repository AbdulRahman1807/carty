# app/controllers/api/v1/payments_controller.rb
module Api
  module V1
    class PaymentsController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:create_order, :verify, :webhook]

      # POST /api/v1/payments/create_order
      # Creates or reuses a pending Razorpay gateway order for a local order.
      # Idempotent: Subsequent calls for an order with an active pending payment return the existing gateway order.
      # Amount is strictly determined by order.total on the server.
      def create_order
        order = find_order
        return render_error("common.not_found", "Order not found", :not_found) unless order
        return unless authorize_order_access!(order)

        order.with_lock do
          # 1. State validations
          if order.payment_status == "paid"
            return render_error("payments.already_paid", "Order has already been paid", :unprocessable_entity)
          end

          if order.status == "cancelled"
            return render_error("payments.order_cancelled", "Order has been cancelled", :unprocessable_entity)
          end

          if order.expired?
            order.expire!
            return render_error("payments.order_expired", "Order has expired and inventory has been released", :unprocessable_entity)
          end

          if order.total.to_f <= 0
            return render_error("payments.invalid_amount", "Order total must be greater than zero", :unprocessable_entity)
          end

          # 2. Check for existing pending payment (Idempotency)
          existing_payment = order.payments.find_by(status: "pending")
          if existing_payment&.payment_reference.present?
            return render_success(
              {
                razorpay_order_id: existing_payment.payment_reference,
                amount: (order.total.to_d * 100).round.to_i,
                currency: existing_payment.currency || "INR",
                key_id: RazorpayService.key_id,
                order_id: order.id,
                order_number: order.order_number,
                is_reused: true
              },
              "payments.order_reused"
            )
          end

          # 3. Create new Razorpay gateway order
          amount_paise = (order.total.to_d * 100).round.to_i
          gateway_order = RazorpayService.create_order(
            amount_paise: amount_paise,
            currency: "INR",
            receipt: order.order_number
          )

          payment = order.payments.create!(
            provider: "razorpay",
            payment_reference: gateway_order.id,
            amount: order.total,
            currency: "INR",
            status: "pending",
            gateway_response: gateway_order.to_h
          )

          render_success(
            {
              razorpay_order_id: payment.payment_reference,
              amount: amount_paise,
              currency: payment.currency,
              key_id: RazorpayService.key_id,
              order_id: order.id,
              order_number: order.order_number,
              is_reused: false
            },
            "payments.order_created",
            nil,
            :created
          )
        end
      rescue ActiveRecord::RecordNotUnique
        # Concurrency fallback: another thread created a pending payment first
        existing_payment = order.payments.reload.find_by(status: "pending")
        if existing_payment&.payment_reference.present?
          render_success(
            {
              razorpay_order_id: existing_payment.payment_reference,
              amount: (order.total.to_d * 100).round.to_i,
              currency: existing_payment.currency || "INR",
              key_id: RazorpayService.key_id,
              order_id: order.id,
              order_number: order.order_number,
              is_reused: true
            },
            "payments.order_reused"
          )
        else
          render_error("payments.concurrency_conflict", "Concurrent payment attempt conflict. Please retry.", :conflict)
        end
      rescue RazorpayService::PaymentError => e
        render_error("payments.gateway_error", e.message, :service_unavailable)
      end

      # POST /api/v1/payments/verify
      # Immediate client-side verification after checkout modal completion.
      # Validates checkout HMAC signature, reconciles with expected order, amount, and currency.
      # Lock Ordering: Strict global lock order: Always Order first, then Payment.
      def verify
        razorpay_order_id = params[:razorpay_order_id]
        razorpay_payment_id = params[:razorpay_payment_id]
        razorpay_signature = params[:razorpay_signature]

        if razorpay_order_id.blank? || razorpay_payment_id.blank? || razorpay_signature.blank?
          return render_error("payments.missing_params", "Missing verification parameters", :bad_request)
        end

        payment = Payment.find_by(payment_reference: razorpay_order_id)
        return render_error("payments.not_found", "Payment record not found", :not_found) unless payment

        order = payment.order
        return unless authorize_order_access!(order)

        # Ensure payment belongs to the specified order if order identifier was supplied
        if params[:order_id].present? && payment.order_id.to_s != params[:order_id].to_s
          return render_error("payments.mismatched_order", "Payment does not belong to the specified order", :unprocessable_entity)
        end
        if params[:order_number].present? && order.order_number != params[:order_number]
          return render_error("payments.mismatched_order", "Payment does not belong to the specified order", :unprocessable_entity)
        end

        # Validate checkout signature using key_secret
        signature_valid = RazorpayService.verify_payment_signature(
          razorpay_order_id: razorpay_order_id,
          razorpay_payment_id: razorpay_payment_id,
          razorpay_signature: razorpay_signature
        )

        unless signature_valid
          payment.mark_failed!("Invalid signature", params.to_unsafe_h)
          return render_error("payments.invalid_signature", "Payment signature verification failed", :unprocessable_entity)
        end

        # Reconcile amount and currency using exact integer minor units
        if params[:amount].present?
          expected_paise = (payment.amount.to_d * 100).round.to_i
          if params[:amount].to_i != expected_paise
            return render_error("payments.amount_mismatch", "Payment amount mismatch", :unprocessable_entity)
          end
        end

        if params[:currency].present? && params[:currency].to_s.upcase != payment.currency.to_s.upcase
          return render_error("payments.currency_mismatch", "Payment currency mismatch", :unprocessable_entity)
        end

        # Reconcile payment & order state under strict lock ordering (Order first, then Payment)
        order.with_lock do
          payment.with_lock do
            if payment.completed?
              return render_success(
                {
                  order_id: order.id,
                  order_number: order.order_number,
                  status: order.status,
                  payment_status: order.payment_status,
                  requires_review: order.status == "payment_requires_review"
                },
                "payments.verified"
              )
            end

            if order.inventory_released? || order.status == "cancelled"
              # Late payment success: Stock was already restored or order was cancelled.
              # Do NOT silently confirm or oversell. Flag for review.
              order.update!(
                status: "payment_requires_review",
                payment_status: "paid"
              )
              payment.mark_completed!(
                params.to_unsafe_h.merge("note" => "Payment received after inventory released; requires review")
              )

              CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)

              render_success(
                {
                  order_id: order.id,
                  order_number: order.order_number,
                  status: order.status,
                  payment_status: order.payment_status,
                  requires_review: true
                },
                "payments.requires_review"
              )
            else
              order.update!(
                status: "confirmed",
                payment_status: "paid"
              )
              order.confirm_coupon_redemption!
              payment.mark_completed!(params.to_unsafe_h)

              CustomerNotificationJob.perform_later("order_confirmation", "Order", order.id) if defined?(CustomerNotificationJob)

              render_success(
                {
                  order_id: order.id,
                  order_number: order.order_number,
                  status: order.status,
                  payment_status: order.payment_status,
                  requires_review: false
                },
                "payments.verified"
              )
            end
          end
        end
      end

      # POST /api/v1/payments/webhook
      # Authoritative payment signal independently authenticated against the RAW request body.
      # Webhook events are processed atomically: Event claim + Lock Order + Lock Payment + State Transition
      # are encapsulated inside a single database transaction. On unexpected failure, the entire
      # transaction rolls back so Razorpay retry can succeed.
      def webhook
        raw_body = request.raw_post
        signature = request.headers["X-Razorpay-Signature"]

        if signature.blank? || !RazorpayService.verify_webhook_signature(raw_body: raw_body, signature: signature)
          return render json: { error: "Invalid webhook signature" }, status: :unauthorized
        end

        payload = JSON.parse(raw_body) rescue {}
        event = payload["event"]
        event_id = payload["event_id"] || payload["id"] || request.headers["X-Razorpay-Event-Id"] || "evt_#{SecureRandom.hex(12)}"

        payment_entity = payload.dig("payload", "payment", "entity") || {}
        gateway_order_id = payment_entity["order_id"]
        gateway_payment_id = payment_entity["id"]

        if gateway_order_id.blank?
          # Gateway ping or event not associated with an order
          return render json: { status: "ignored" }, status: :ok
        end

        payment = Payment.find_by(payment_reference: gateway_order_id)
        unless payment
          return render json: { status: "order_not_found" }, status: :ok
        end

        # ATOMIC WEBHOOK PROCESSING: Everything occurs inside a single database transaction.
        ActiveRecord::Base.transaction do
          # 1. Claim event ID under unique constraint inside the transaction
          payment_event = nil
          begin
            payment_event = PaymentEvent.create!(
              event_id: event_id,
              event_type: event,
              payment: payment,
              payload: payload,
              status: "processing"
            )
          rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
            if e.is_a?(ActiveRecord::RecordNotUnique) || e.record&.errors&.of_kind?(:event_id, :taken)
              # Duplicate event: Already processed in a previously committed transaction
              return render json: { status: "already_processed", event_id: event_id }, status: :ok
            else
              raise
            end
          end

          # 2. Strict global lock ordering: Always lock Order first, then Payment!
          order = payment.order
          order.with_lock do
            payment.with_lock do
              case event
              when "payment.captured", "order.paid"
                # 3. Currency & Amount integer minor-unit reconciliation
                event_amount = payment_entity["amount"].to_i
                event_currency = payment_entity["currency"].to_s.upcase
                expected_paise = (payment.amount.to_d * 100).round.to_i
                expected_currency = payment.currency.to_s.upcase

                if event_amount > 0 && event_amount != expected_paise
                  order.update!(status: "payment_requires_review")
                  payment.update!(
                    gateway_payment_id: gateway_payment_id,
                    gateway_response: payload.merge("mismatch" => "Amount mismatch: expected #{expected_paise}, got #{event_amount}")
                  )
                  payment_event.update!(status: "amount_mismatch")
                  CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)
                  return render json: { status: "amount_mismatch" }, status: :ok
                end

                if event_currency.present? && event_currency != expected_currency
                  order.update!(status: "payment_requires_review")
                  payment.update!(
                    gateway_payment_id: gateway_payment_id,
                    gateway_response: payload.merge("mismatch" => "Currency mismatch: expected #{expected_currency}, got #{event_currency}")
                  )
                  payment_event.update!(status: "currency_mismatch")
                  CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)
                  return render json: { status: "currency_mismatch" }, status: :ok
                end

                # 4. Duplicate captured event check
                if payment.completed?
                  payment_event.update!(status: "already_completed")
                  return render json: { status: "already_completed" }, status: :ok
                end

                # 5. Check inventory and order status
                if order.inventory_released? || order.status == "cancelled"
                  # Late payment success after inventory release: flag for review
                  order.update!(
                    status: "payment_requires_review",
                    payment_status: "paid"
                  )
                  payment.mark_completed!(payload)
                  payment_event.update!(status: "requires_review")
                  CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)
                else
                  order.update!(
                    status: "confirmed",
                    payment_status: "paid"
                  )
                  order.confirm_coupon_redemption!
                  payment.mark_completed!(payload)
                  payment_event.update!(status: "completed")
                  CustomerNotificationJob.perform_later("order_confirmation", "Order", order.id) if defined?(CustomerNotificationJob)
                end

              when "payment.failed"
                # Delayed failure event: If payment already completed, PRESERVE completed state!
                if payment.completed?
                  payment_event.update!(status: "preserved_completed_state")
                  return render json: { status: "preserved_completed_state" }, status: :ok
                end

                # Pending payment: Record failure without releasing inventory (order remains eligible for retry)
                payment.mark_failed!(payment_entity["error_description"], payload)
                payment_event.update!(status: "failed")
                CustomerNotificationJob.perform_later("payment_failed", "Payment", payment.id) if defined?(CustomerNotificationJob)
              end
            end
          end
        end

        render json: { status: "success", event_id: event_id }, status: :ok
      rescue StandardError => e
        # On unexpected exception, transaction rolls back so event is not marked handled and gateway retries
        Rails.logger.error("[PaymentsController#webhook] Processing error: #{e.message}")
        render json: { error: "Webhook processing error" }, status: :internal_server_error
      end

      # POST /api/v1/payments/refund
      # Controlled, recoverable, and idempotent refund workflow for admins
      def refund
        unless current_user&.admin?
          return render_error("common.forbidden", "Only administrators can issue refunds", :forbidden)
        end

        payment = Payment.find_by(id: params[:payment_id]) ||
                  Payment.find_by(payment_reference: params[:razorpay_order_id])
        return render_error("payments.not_found", "Payment record not found", :not_found) unless payment

        order = payment.order
        return render_error("common.forbidden", "Not authorized for this store", :forbidden) unless order.org_id == current_user.org_id

        # Strict lock ordering: Order first, then Payment
        order.with_lock do
          payment.with_lock do
            unless payment.completed? || payment.status == "refunded"
              return render_error("payments.cannot_refund", "Only completed payments can be refunded", :unprocessable_entity)
            end

            idempotency_key = params[:idempotency_key].presence || "rfnd_key_#{payment.id}_#{params[:amount_paise] || payment.amount}"
            existing_op = payment.refund_operations.find_by(idempotency_key: idempotency_key)

            if existing_op&.processed?
              # Idempotent response: return previously processed refund
              return render_success(
                {
                  payment_id: payment.id,
                  order_id: order.id,
                  order_status: order.status,
                  payment_status: payment.status,
                  refund_id: existing_op.gateway_refund_id,
                  idempotency_key: idempotency_key,
                  is_reused: true
                },
                "payments.refunded"
              )
            elsif existing_op&.reconciliation_needed?
              return render_error("payments.refund_failed", "Refund is currently pending gateway reconciliation. Do not submit duplicate refund.", :conflict)
            end

            amount_paise = params[:amount_paise].presence || (payment.amount.to_d * 100).round.to_i
            refund_amount = (amount_paise.to_d / 100).round(2)

            refund_op = existing_op || payment.refund_operations.create!(
              amount: refund_amount,
              currency: payment.currency,
              status: "requested",
              idempotency_key: idempotency_key,
              requested_by: current_user,
              reason: params[:reason]
            )

            refund_op.mark_submitted!

            begin
              refund_resp = RazorpayService.refund_payment(
                payment_id: payment.gateway_payment_id || payment.payment_reference,
                amount_paise: amount_paise,
                notes: { "refund_reason" => params[:reason] || "Admin initiated refund", "idempotency_key" => idempotency_key }
              )

              refund_op.mark_processed!(refund_resp.id, refund_resp.to_h)

              payment.update!(
                status: "refunded",
                gateway_response: payment.gateway_response.to_h.merge("refund" => refund_resp.to_h)
              )

              # Update payment_status without modifying order.status (order retains shipped/review/cancelled status)
              order.update!(payment_status: "refunded")

              CustomerNotificationJob.perform_later("refund_processed", "RefundOperation", refund_op.id) if defined?(CustomerNotificationJob)

              render_success(
                {
                  payment_id: payment.id,
                  order_id: order.id,
                  order_status: order.status,
                  payment_status: payment.status,
                  refund_id: refund_resp.id,
                  idempotency_key: idempotency_key,
                  is_reused: false
                },
                "payments.refunded"
              )
            rescue RazorpayService::PaymentError => e
              refund_op.mark_failed!(e.message)
              render_error("payments.refund_failed", e.message, :unprocessable_entity)
            rescue StandardError => e
              # Network timeout or gateway uncertainty: flag for reconciliation rather than blindly retrying
              refund_op.mark_reconciliation_needed!(e.message)
              Rails.logger.error("[PaymentsController#refund] Gateway timeout or uncertainty: #{e.message}")
              render_error("payments.refund_failed", "Refund request timed out. Status is marked for reconciliation; do not retry blindly.", :service_unavailable)
            end
          end
        end
      end

      private

      def find_order
        if params[:order_id].present?
          Order.find_by(id: params[:order_id])
        elsif params[:order_number].present?
          Order.find_by(order_number: params[:order_number])
        end
      end

      def authorize_order_access!(order)
        if current_user.present?
          return true if current_user.admin? && order.org_id == current_user.org_id
          return true if order.user_id == current_user.id

          render_error("common.forbidden", "Not authorized to access this order", :forbidden)
          false
        else
          # Allow unauthenticated access only if order was created via guest checkout
          if order.user&.email_address&.start_with?("guest-orders+")
            true
          else
            render_error("common.unauthorized", "Authentication required for this order", :unauthorized)
            false
          end
        end
      end
    end
  end
end
