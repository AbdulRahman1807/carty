# app/controllers/api/v1/payments_controller.rb
module Api
  module V1
    class PaymentsController < ApplicationController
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

          if order.cash_on_delivery?
            return render_error("payments.order_not_payable", "This order is paid in cash on delivery", :unprocessable_entity)
          end

          unless order.status == "pending" && order.payment_status == "unpaid"
            return render_error(
              "payments.order_not_payable",
              "Order is not eligible for payment in its current status (#{order.status}/#{order.payment_status})",
              :unprocessable_entity
            )
          end

          if order.expired?
            order.expire!
            return render_error("payments.order_expired", "Order has expired and inventory has been released", :unprocessable_entity)
          end

          unless order.total.to_d.positive?
            return render_error("payments.invalid_amount", "Order total must be greater than zero", :unprocessable_entity)
          end

          # 2. Check for existing pending payment (Idempotency)
          existing_payment = order.payments.find_by(status: "pending")
          if existing_payment&.payment_reference.present?
            return render_success(
              {
                razorpay_order_id: existing_payment.payment_reference,
                amount: Inr.to_paise(order.total),
                currency: existing_payment.currency || "INR",
                key_id: gateway.key_id,
                order_id: order.id,
                order_number: order.order_number,
                is_reused: true,
              },
              "payments.order_reused"
            )
          end

          # 3. Create new Razorpay gateway order
          amount_paise = Inr.to_paise(order.total)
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
              is_reused: false,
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
              amount: Inr.to_paise(order.total),
              currency: existing_payment.currency || "INR",
              key_id: gateway.key_id,
              order_id: order.id,
              order_number: order.order_number,
              is_reused: true,
            },
            "payments.order_reused"
          )
        else
          render_error("payments.concurrency_conflict", "Concurrent payment attempt conflict. Please retry.", :conflict)
        end
      rescue RazorpayGateway::GatewayError => e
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
          # Reject only. A bad signature is client input and must not change payment state
          # (anyone holding the order could otherwise mark a genuine pending payment failed).
          Rails.logger.warn("[PaymentsController#verify] Invalid checkout signature for payment #{payment.id}")
          return render_error("payments.invalid_signature", "Payment signature verification failed", :unprocessable_entity)
        end

        # Reconcile amount and currency using exact integer minor units
        if params[:amount].present?
          expected_paise = Inr.to_paise(payment.amount)
          if params[:amount].to_i != expected_paise
            return render_error("payments.amount_mismatch", "Payment amount mismatch", :unprocessable_entity)
          end
        end

        if params[:currency].present? && params[:currency].to_s.upcase != payment.currency.to_s.upcase
          return render_error("payments.currency_mismatch", "Payment currency mismatch", :unprocessable_entity)
        end

        # A valid signature only proves authorization. Confirm (or perform) capture with the
        # gateway before confirming the order. HTTP happens here, outside any row lock.
        capture_data = {}
        unless payment.completed?
          capture = PaymentCaptureCheck.call(gateway: gateway, payment: payment, gateway_payment_id: razorpay_payment_id)
          capture_data = capture.gateway_data

          if capture.mismatch?
            flagged = false
            order.with_lock do
              payment.with_lock do
                # A concurrent webhook may have applied a valid capture meanwhile; never override it.
                next if payment.completed?

                order.flag_payment_review!(reason: capture.message, metadata: { "payment_id" => payment.id, "source" => "verify" })
                payment.update!(
                  gateway_payment_id: razorpay_payment_id,
                  gateway_response: payment.gateway_response.to_h.merge("mismatch" => capture.message, "gateway_payment" => capture.gateway_data)
                )
                flagged = true
              end
            end
            if flagged
              Notifications.deliver_later("payment_requires_review", order, payment_id: payment.id)
              Notifications.deliver_later("staff_payment_review", order, reason: "payment_mismatch")
            end
            return render_success(
              { order_id: order.id, order_number: order.order_number, status: order.status,
                payment_status: order.payment_status, requires_review: true, processing: false, },
              "payments.requires_review"
            )
          end

          if capture.failed?
            payment.with_lock { payment.mark_failed!(capture.message, capture.gateway_data) }
            return render_error("payments.failed", "Payment was not completed: #{capture.message}", :unprocessable_entity)
          end

          if capture.pending?
            # Not captured yet (or gateway unreachable). Do not confirm; the payment.captured
            # webhook is authoritative and will confirm the order once settled.
            return render_success(
              { order_id: order.id, order_number: order.order_number, status: order.status,
                payment_status: order.payment_status, requires_review: false, processing: true, },
              "payments.processing",
              nil,
              :accepted
            )
          end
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
                  requires_review: order.status == "payment_requires_review",
                },
                "payments.verified"
              )
            end

            outcome = PaymentConfirmation.apply!(
              order: order,
              payment: payment,
              gateway_payment_id: razorpay_payment_id,
              gateway_data: { "razorpay_order_id" => razorpay_order_id, "gateway_payment" => capture_data },
              source: "verify"
            )

            render_success(
              {
                order_id: order.id,
                order_number: order.order_number,
                status: order.status,
                payment_status: order.payment_status,
                requires_review: outcome == :requires_review || order.payment_requires_review?,
                duplicate_payment: outcome == :duplicate,
              },
              outcome == :requires_review ? "payments.requires_review" : "payments.verified",
              (outcome == :duplicate ? "This order was already paid. Your additional payment will be refunded." : nil)
            )
          end
        end
      end

      # POST /api/v1/payments/webhook
      # Authoritative payment signal independently authenticated against the RAW request body.
      # Webhook events are processed atomically: Event claim + Lock Order + Lock Payment + State Transition
      # are encapsulated inside a single database transaction. On unexpected failure, the entire
      # transaction rolls back so Razorpay retry can succeed.
      #
      # Answers with bare `{ status: }` / `{ error: }` bodies, not the render_success envelope:
      # Razorpay only reads the HTTP status, and the bodies are what the webhook logs and tests match.
      def webhook
        raw_body = request.raw_post
        signature = request.headers["X-Razorpay-Signature"]

        if signature.blank?
          return render json: { error: "Invalid webhook signature" }, status: :unauthorized
        end

        store = Organization.current_store
        gateway = RazorpayGateway.for_store(store)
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
                event_amount = payment_entity["amount"]
                event_currency = payment_entity["currency"].to_s.upcase
                expected_paise = Inr.to_paise(payment.amount)
                expected_currency = payment.currency.to_s.upcase

                # Replays / late duplicates of an already-applied capture are no-ops (checked
                # first so a malformed duplicate can never flag an already-fulfilled order).
                if payment.completed?
                  payment_event.update!(status: "already_completed")
                  return render json: { status: "already_completed" }, status: :ok
                end

                # Strict reconciliation: payment id, gateway order, amount and currency must all match.
                mismatch =
                  if gateway_order_id.present? && payment.payment_reference.present? && gateway_order_id != payment.payment_reference
                    "Gateway order mismatch: expected #{payment.payment_reference}, got #{gateway_order_id}"
                  elsif payment.gateway_payment_id.present? && gateway_payment_id.present? && payment.gateway_payment_id != gateway_payment_id
                    "Gateway payment id mismatch: expected #{payment.gateway_payment_id}, got #{gateway_payment_id}"
                  elsif event_amount.blank? || event_amount.to_i != expected_paise
                    "Amount mismatch: expected #{expected_paise}, got #{event_amount.inspect}"
                  elsif event_currency.blank? || event_currency != expected_currency
                    "Currency mismatch: expected #{expected_currency}, got #{event_currency.presence.inspect}"
                  elsif payment_entity["status"].present? && payment_entity["status"] != "captured"
                    "Unexpected payment status '#{payment_entity['status']}' on #{event}"
                  end

                if mismatch
                  order.flag_payment_review!(reason: mismatch, metadata: { "payment_id" => payment.id, "source" => "webhook", "event" => event })
                  payment.update!(
                    gateway_payment_id: payment.gateway_payment_id.presence || gateway_payment_id,
                    gateway_response: payment.gateway_response.to_h.merge("mismatch" => mismatch, "mismatch_event" => event_payload)
                  )
                  payment_event.update!(status: mismatch.start_with?("Currency") ? "currency_mismatch" : "amount_mismatch")
                  Notifications.deliver_later("payment_requires_review", order, payment_id: payment.id)
                  Notifications.deliver_later("staff_payment_review", order, reason: "payment_mismatch")
                  return render json: { status: payment_event.status }, status: :ok
                end

                outcome = PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: gateway_payment_id,
                                                     gateway_data: event_payload, source: "webhook:#{event}")
                payment_event.update!(status: { confirmed: "completed", requires_review: "requires_review", already_completed: "already_completed", duplicate: "duplicate_payment" }.fetch(outcome))

              when "payment.authorized"
                # Manual-capture accounts: capture asynchronously (HTTP must not run under these locks).
                # The resulting payment.captured webhook confirms the order.
                if payment.pending?
                  CapturePaymentJob.perform_later(payment.id, gateway_payment_id)
                  payment_event.update!(status: "capture_enqueued")
                else
                  payment_event.update!(status: "ignored_not_pending")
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
                Notifications.deliver_later("payment_failed", payment)

              when "refund.processed"
                refund_entity = payload.dig("payload", "refund", "entity") || {}
                gateway_refund_id = refund_entity["id"]
                notes = refund_entity["notes"] || {}
                idempotency_key = notes["idempotency_key"].presence || refund_entity["idempotency_key"].presence

                # Correlate by gateway_refund_id first, then by stable notes.idempotency_key
                refund_op = nil
                refund_op = payment.refund_operations.find_by(gateway_refund_id: gateway_refund_id) if gateway_refund_id.present?
                refund_op ||= payment.refund_operations.find_by(idempotency_key: idempotency_key) if idempotency_key.present?

                if refund_op.present?
                  refund_op.observation_generation += 1
                  refund_op.last_gateway_observed_at = Time.current
                  refund_op.last_gateway_status = "processed"
                  refund_op.save! if refund_op.changed?

                  RefundService.apply_refund_success!(
                    refund_op: refund_op,
                    gateway_refund_id: gateway_refund_id,
                    gateway_response: event_payload,
                    reason: notes["refund_reason"].presence || "Webhook refund.processed"
                  )
                else
                  # Unified external refund ingestion with payload validation & prospective math
                  PaymentRefundAuditService.ingest_external_refund!(payment, refund_entity)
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
                  refund_op.observation_generation += 1
                  refund_op.last_gateway_observed_at = Time.current
                  refund_op.last_gateway_status = "failed"
                  refund_op.save! if refund_op.changed?

                  if refund_op.processed?
                    payment_event.update!(status: "preserved_processed_state")
                  else
                    refund_op.mark_failed!(err_desc, event_payload)
                    payment_event.update!(status: "failed")
                  end
                else
                  PaymentRefundAuditService.ingest_external_refund!(payment, refund_entity)
                  payment_event.update!(status: "failed")
                end
              end
            end
          end
        end

        render json: { status: "success", event_id: event_id }, status: :ok
      rescue StandardError => e
        # On unexpected exception, transaction rolls back so event is not marked handled and gateway retries
        Rails.logger.error("[PaymentsController#webhook] Processing error: #{e.message}")
        Rails.error.report(e, handled: true, context: { webhook_event_id: event_id })
        render json: { error: "Webhook processing error" }, status: :internal_server_error
      end

      # POST /api/v1/payments/refund
      # Controlled, recoverable, and idempotent refund workflow for the store owner
      def refund
        # The order's store is checked below, once the payment is found.
        unless current_user&.owner?
          return render_error("common.forbidden", "Only the store owner can issue refunds", :forbidden)
        end

        payment = Payment.find_by(id: params[:payment_id]) ||
                  Payment.find_by(payment_reference: params[:razorpay_order_id])
        return render_error("payments.not_found", "Payment record not found", :not_found) unless payment

        order = payment.order
        return render_error("common.forbidden", "Not authorized for this store", :forbidden) unless order.org_id == current_user.org_id

        begin
          amount = requested_refund_amount(payment)
        rescue ArgumentError
          return render_error("common.validation_error", "amount_paise must be a whole number of paise", :unprocessable_entity)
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

        result = if payment.cash?
          # Collected in cash on delivery: the owner refunded the customer and records how.
          RefundService.record_manual_refund(
            payment: payment,
            amount: amount,
            refund_method: params[:refund_method],
            reference: params[:refund_reference],
            reason: params[:reason],
            actor: current_user,
            idempotency_key: idempotency_key,
            log_activity: true
          )
        else
          RefundService.process_refund(
            payment: payment,
            amount: amount,
            reason: params[:reason],
            actor: current_user,
            idempotency_key: idempotency_key,
            log_activity: true
          )
        end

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
              is_reused: result[:is_reused],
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
          return true if current_user.store_team? && order.org_id == current_user.org_id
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
