# app/services/refund_service.rb
# frozen_string_literal: true

class RefundService
  class RefundError < StandardError; end

  # Executes an authoritative, idempotent refund against a completed payment.
  # Adheres strictly to global lock ordering: Order first, then Payment.
  def self.process_refund(payment:, amount:, reason: nil, actor: nil, idempotency_key: nil)
    raise RefundError, "Payment is required" unless payment

    order = payment.order
    raise RefundError, "Order not found for payment" unless order

    # Strict global lock ordering: ALWAYS lock Order first, then Payment!
    order.with_lock do
      payment.with_lock do
        # 1. Idempotency check with existing key happens first before status / amount check
        if idempotency_key.present?
          existing_op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
          if existing_op&.processed?
            return {
              success: true,
              refund_operation: existing_op,
              payment: payment,
              order: order,
              is_reused: true,
              status_code: :ok
            }
          elsif existing_op&.reconciliation_needed?
            return {
              success: false,
              error: "Refund is currently pending gateway reconciliation. Do not submit duplicate refund.",
              status_code: :conflict
            }
          end
        end

        unless payment.completed? || payment.status == "partially_refunded" || payment.status == "refunded"
          return {
            success: false,
            error: "Only completed payments can be refunded (current status: #{payment.status})",
            status_code: :unprocessable_entity
          }
        end

        amount = BigDecimal(amount.to_s).round(2, BigDecimal::ROUND_HALF_UP)
        if amount <= 0
          return { success: false, error: "Refund amount must be greater than zero", status_code: :unprocessable_entity }
        end

        amount_paise = (amount * 100).round.to_i
        key = idempotency_key.presence || "rfnd_key_#{payment.id}_#{amount_paise}"

        already_refunded = payment.total_refunded_amount
        remaining_balance = payment.amount - already_refunded

        if amount > remaining_balance
          return {
            success: false,
            error: "Refund amount (₹#{amount}) exceeds remaining refundable balance (₹#{remaining_balance})",
            status_code: :unprocessable_entity
          }
        end

        refund_op = existing_op || payment.refund_operations.create!(
          amount: amount,
          currency: payment.currency,
          status: "requested",
          idempotency_key: key,
          requested_by: actor,
          reason: reason
        )

        refund_op.mark_submitted!

        begin
          gateway = RazorpayGateway.for_store(order.organization) || RazorpayGateway.for_standalone
          refund_resp = if gateway
            gateway.refund_payment(
              payment_id: payment.gateway_payment_id || payment.payment_reference,
              amount_paise: amount_paise,
              notes: {
                "refund_reason" => reason || "Refund initiated",
                "idempotency_key" => key
              }
            )
          else
            RazorpayService.refund_payment(
              payment_id: payment.gateway_payment_id || payment.payment_reference,
              amount_paise: amount_paise,
              notes: {
                "refund_reason" => reason || "Refund initiated",
                "idempotency_key" => key
              }
            )
          end

          refund_op.mark_processed!(refund_resp.id, refund_resp.to_h)

          new_total_refunded = already_refunded + amount
          is_full_refund = new_total_refunded >= payment.amount

          new_payment_status = is_full_refund ? "refunded" : "partially_refunded"
          new_order_payment_status = is_full_refund ? "refunded" : "partially_refunded"

          payment.update!(
            status: new_payment_status,
            gateway_response: payment.gateway_response.to_h.merge("refund" => refund_resp.to_h)
          )

          # Update payment_status without altering fulfillment status
          order.update!(payment_status: new_order_payment_status)

          order.record_fulfillment_event!(
            event_type: "refund_completed",
            to_status: order.status,
            actor: actor,
            notes: reason,
            metadata: {
              "refund_id" => refund_resp.id,
              "amount" => amount.to_s,
              "is_full_refund" => is_full_refund,
              "payment_status" => new_order_payment_status
            }
          )

          CustomerNotificationJob.perform_later("refund_processed", "RefundOperation", refund_op.id) if defined?(CustomerNotificationJob)

          {
            success: true,
            refund_operation: refund_op,
            payment: payment,
            order: order,
            is_reused: false,
            status_code: :ok
          }
        rescue RazorpayService::PaymentError => e
          refund_op.mark_failed!(e.message)
          {
            success: false,
            error: e.message,
            status_code: :unprocessable_entity
          }
        rescue StandardError => e
          refund_op.mark_reconciliation_needed!(e.message)
          Rails.logger.error("[RefundService] Gateway timeout or uncertainty: #{e.message}")
          {
            success: false,
            error: "Refund request timed out. Status is marked for reconciliation; do not retry blindly.",
            status_code: :service_unavailable
          }
        end
      end
    end
  end
end
