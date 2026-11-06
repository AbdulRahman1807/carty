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

        gateway = RazorpayGateway.for_store(order.organization)
        unless gateway&.configured?
          return render_error("payments.merchant_gateway_not_configured", "Payment gateway is not configured for this store", :unprocessable_entity)
        end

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
                key_id: gateway.key_id,
                order_id: order.id,
                order_number: order.order_number,
                is_reused: true
              },
              "payments.order_reused"
            )
          end

          # 3. Create new Razorpay gateway order
          amount_paise = (order.total.to_d * 100).round.to_i
          gateway_order = gateway.create_order(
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
              key_id: gateway.key_id,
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
              key_id: gateway&.key_id || RazorpayService.key_id,
              order_id: order.id,
              order_number: order.order_number,
              is_reused: true
            },
            "payments.order_reused"
          )
        else
          render_error("payments.concurrency_conflict", "Concurrent payment attempt conflict. Please retry.", :conflict)
        end
      rescue RazorpayGateway::GatewayError, RazorpayService::PaymentError => e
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

        gateway = RazorpayGateway.for_store(order.organization)
        unless gateway
          return render_error("payments.gateway_not_configured", "Payment gateway is not configured for this store", :unprocessable_entity)
        end

        # Ensure payment belongs to the specified order if order identifier was supplied
        if params[:order_id].present? && payment.order_id.to_s != params[:order_id].to_s
          return render_error("payments.mismatched_order", "Payment does not belong to the specified order", :unprocessable_entity)
        end
        if params[:order_number].present? && order.order_number != params[:order_number]
          return render_error("payments.mismatched_order", "Payment does not belong to the specified order", :unprocessable_entity)
        end

        # Validate checkout signature using key_secret
        signature_valid = gateway.verify_payment_signature(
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

        if signature.blank?
          return render json: { error: "Invalid webhook signature" }, status: :unauthorized
        end

        target_slug = params[:store_slug].presence || params[:tenant_slug].presence
        target_store = target_slug ? Organization.find_by(slug: target_slug) : nil
        store = target_store || Organization.current_store
        gateway = RazorpayGateway.for_store(store) || RazorpayGateway.for_standalone
        unless gateway&.verify_webhook_signature(raw_body: raw_body, signature: signature)
          return render json: { error: "Invalid webhook signature" }, status: :unauthorized
        end

        payload = JSON.parse(raw_body) rescue {}
        event = payload["event"]
        event_id = payload["event_id"] || payload["id"] || request.headers["X-Razorpay-Event-Id"] || "evt_#{SecureRandom.hex(12)}"

        payment_entity = payload.dig("payload", "payment", "entity") || {}
        refund_entity = payload.dig("payload", "refund", "entity") || {}
        gateway_order_id = payment_entity["order_id"]
        gateway_payment_id = payment_entity["id"] || refund_entity["payment_id"]

        if gateway_order_id.blank? && gateway_payment_id.blank?
          # Gateway ping or event not associated with an order or payment
          return render json: { status: "ignored" }, status: :ok
        end

        payment = nil
        payment = Payment.find_by(payment_reference: gateway_order_id) if gateway_order_id.present?
        payment ||= Payment.find_by(gateway_payment_id: gateway_payment_id) if gateway_payment_id.present?
        unless payment
          return render json: { status: "order_not_found" }, status: :ok
        end

        if target_slug.present? && target_store.present? && payment.order.org_id != target_store.id
          return render json: { error: "Cross-store webhook event rejected: Order belongs to store #{payment.order.org_id}, not #{target_store.id}" }, status: :forbidden
        end

        # ATOMIC WEBHOOK PROCESSING: Everything occurs inside a single database transaction.
        ActiveRecord::Base.transaction do
          # 1. Claim event ID under unique constraint inside the transaction
          payment_event = nil
          event_payload = payload.is_a?(Hash) ? payload.deep_dup : payload
          payment.scrub_pii_hash!(event_payload) if payment.order&.user&.deleted? && event_payload.is_a?(Hash)

          begin
            payment_event = PaymentEvent.create!(
              event_id: event_id,
              event_type: event,
              payment: payment,
              payload: event_payload,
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
                  mismatch_resp = (event_payload.is_a?(Hash) ? event_payload : {}).merge("mismatch" => "Amount mismatch: expected #{expected_paise}, got #{event_amount}")
                  payment.update!(
                    gateway_payment_id: gateway_payment_id,
                    gateway_response: mismatch_resp
                  )
                  payment_event.update!(status: "amount_mismatch")
                  CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)
                  return render json: { status: "amount_mismatch" }, status: :ok
                end

                if event_currency.present? && event_currency != expected_currency
                  order.update!(status: "payment_requires_review")
                  mismatch_resp = (event_payload.is_a?(Hash) ? event_payload : {}).merge("mismatch" => "Currency mismatch: expected #{expected_currency}, got #{event_currency}")
                  payment.update!(
                    gateway_payment_id: gateway_payment_id,
                    gateway_response: mismatch_resp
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
                  payment.mark_completed!(event_payload)
                  payment_event.update!(status: "requires_review")
                  CustomerNotificationJob.perform_later("payment_requires_review", "Order", order.id, { "payment_id" => payment.id }) if defined?(CustomerNotificationJob)
                else
                  order.update!(
                    status: "confirmed",
                    payment_status: "paid"
                  )
                  order.confirm_coupon_redemption!
                  payment.mark_completed!(event_payload)
                  payment_event.update!(status: "completed")
                  CustomerNotificationJob.perform_later("order_confirmation", "Order", order.id) if defined?(CustomerNotificationJob)
                end

              when "payment.failed"
                # Delayed failure event: If payment already completed or refunded, PRESERVE completed state!
                if payment.completed? || payment.refunded? || payment.partially_refunded?
                  payment_event.update!(status: "preserved_completed_state")
                  return render json: { status: "preserved_completed_state" }, status: :ok
                end

                # Pending payment: Record failure without releasing inventory (order remains eligible for retry)
                payment.mark_failed!(payment_entity["error_description"], event_payload)
                payment_event.update!(status: "failed")
                CustomerNotificationJob.perform_later("payment_failed", "Payment", payment.id) if defined?(CustomerNotificationJob)

              when "refund.processed"
                refund_entity = payload.dig("payload", "refund", "entity") || {}
                gateway_refund_id = refund_entity["id"]
                refund_amount_paise = refund_entity["amount"].to_i
                refund_amount = (refund_amount_paise.to_d / 100).round(2)
                notes = refund_entity["notes"] || {}
                idempotency_key = notes["idempotency_key"].presence || refund_entity["idempotency_key"].presence

                # Correlate by gateway_refund_id first, then by stable notes.idempotency_key
                # ELIMINATE ambiguous amount-only fallback!
                refund_op = nil
                refund_op = payment.refund_operations.find_by(gateway_refund_id: gateway_refund_id) if gateway_refund_id.present?
                refund_op ||= payment.refund_operations.find_by(idempotency_key: idempotency_key) if idempotency_key.present?

                if refund_op.nil?
                  # Ingest external direct refund initiated from gateway dashboard
                  begin
                    refund_op = payment.refund_operations.create!(
                      amount: refund_amount,
                      currency: payment.currency,
                      status: "submitted",
                      gateway_refund_id: gateway_refund_id,
                      idempotency_key: "ext_rfnd_#{gateway_refund_id || SecureRandom.hex(12)}",
                      reason: notes["refund_reason"].presence || "Direct gateway refund (#{gateway_refund_id})",
                      gateway_response: event_payload
                    )
                  rescue ActiveRecord::RecordNotUnique
                    refund_op = payment.refund_operations.find_by(gateway_refund_id: gateway_refund_id) ||
                                RefundOperation.find_by(gateway_refund_id: gateway_refund_id)
                  end
                end

                if refund_op.present?
                  RefundService.apply_refund_success!(
                    refund_op: refund_op,
                    gateway_refund_id: gateway_refund_id,
                    gateway_response: event_payload,
                    reason: notes["refund_reason"].presence || "Webhook refund.processed"
                  )
                end

                payment_event.update!(status: "completed")

              when "refund.failed"
                refund_entity = payload.dig("payload", "refund", "entity") || {}
                gateway_refund_id = refund_entity["id"]
                err_desc = refund_entity["error_description"] || "Gateway refund failed"
                notes = refund_entity["notes"] || {}
                idempotency_key = notes["idempotency_key"].presence || refund_entity["idempotency_key"].presence

                refund_op = nil
                refund_op = payment.refund_operations.find_by(gateway_refund_id: gateway_refund_id) if gateway_refund_id.present?
                refund_op ||= payment.refund_operations.find_by(idempotency_key: idempotency_key) if idempotency_key.present?

                if refund_op.present?
                  if refund_op.processed?
                    payment_event.update!(status: "preserved_processed_state")
                  else
                    refund_op.mark_failed!(err_desc, event_payload)
                    payment_event.update!(status: "failed")
                  end
                else
                  payment_event.update!(status: "unmatched_refund_failed")
                end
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

        amount_paise = params[:amount_paise].presence
        amount = if amount_paise.present?
          (amount_paise.to_d / 100).round(2)
        elsif params[:amount].present?
          params[:amount].to_d.round(2)
        else
          payment.amount
        end

        # Require a valid idempotency key to prevent accidental duplicate refunds on retry
        idempotency_key = params[:idempotency_key].presence ||
                          request.headers["Idempotency-Key"].presence ||
                          request.headers["X-Idempotency-Key"].presence

        if idempotency_key.blank?
          return render_error(
            "common.operation_failed",
            "Idempotency-Key header or idempotency_key parameter is required to initiate a refund",
            :bad_request
          )
        end

        unless idempotency_key.is_a?(String) && idempotency_key.length.between?(10, 128) && idempotency_key.match?(/\A[a-zA-Z0-9_\-.:]+\z/)
          return render_error(
            "common.validation_error",
            "Idempotency key must be between 10 and 128 characters and contain only alphanumeric, dash, underscore, colon, or dot characters",
            :unprocessable_entity
          )
        end

        result = RefundService.process_refund(
          payment: payment,
          amount: amount,
          reason: params[:reason],
          actor: current_user,
          idempotency_key: idempotency_key
        )

        if result[:success]
          status_symbol = result[:status_code] || (result[:status] == "pending" ? :accepted : :ok)
          render_success(
            {
              payment_id: payment.id,
              order_id: order.id,
              order_status: order.status,
              payment_status: payment.reload.status,
              refund_id: result[:refund_operation].gateway_refund_id,
              idempotency_key: result[:refund_operation].idempotency_key,
              status: result[:refund_operation].status,
              operation_status: result[:refund_operation].status,
              is_reused: result[:is_reused]
            },
            "common.success",
            result[:status] == "pending" ? "accepted" : "Refund processed successfully",
            status_symbol
          )
        else
          render_error("common.operation_failed", result[:error], result[:status_code])
        end
      end

      private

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

      def authorize_order_access!(order)
        target_org = current_user&.organization || Current.store || Organization.current_store
        unless target_org && order.org_id == target_org.id
          render_error("common.forbidden", "Not authorized to access this order", :forbidden)
          return false
        end

        if current_user.present?
          return true if current_user.admin? && order.org_id == current_user.org_id
          return true if order.user_id == current_user.id

          render_error("common.forbidden", "Not authorized to access this order", :forbidden)
          false
        else
          # Allow unauthenticated access only if order was created via guest checkout AND a valid guest token is presented
          if order.guest?
            token = extract_guest_token
            if token.present? && order.valid_guest_token?(token)
              true
            else
              render_error("common.unauthorized", "Valid guest order authorization token is required", :unauthorized)
              false
            end
          else
            render_error("common.unauthorized", "Authentication required for this order", :unauthorized)
            false
          end
        end
      end

      def extract_guest_token
        token = request.headers["X-Guest-Order-Token"].presence
        token = token.sub(/\ABearer\s+/i, "") if token.present?
        if token.blank? && (request.post? || request.patch? || request.put?)
          token = params[:guest_token].presence || params.dig(:order, :guest_token).presence
        end
        token&.strip
      end
    end
  end
end
