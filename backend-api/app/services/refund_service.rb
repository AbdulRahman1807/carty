# app/services/refund_service.rb
# frozen_string_literal: true

class RefundService
  class RefundError < StandardError; end

  # Executes an authoritative, durable, and idempotent refund against a completed payment.
  # Two-phase architecture:
  # Phase 1: Local transaction reserves balance and commits a RefundOperation in 'submitted' state under Order->Payment locks.
  # Phase 2: Gateway HTTP dispatch occurs OUTSIDE of database row locks.
  # Phase 3: Short transaction updates RefundOperation, Payment, and Order status under Order->Payment locks.
  # `log_activity: true` records the refund in the store's activity log (ActivityEvent) in the
  # same transaction that reserves it. Refunds issued by hand pass it; refunds that follow from
  # a cancellation or return are logged with that action instead.
  # order_return: the return this refund is for, so its credit note reverses the returned lines.
  # An automatic refund (cancellation or return) that was refused before anything was reserved.
  class AutomaticRefundRefused < StandardError; end

  def self.process_refund(payment:, amount:, reason: nil, actor: nil, idempotency_key: nil, log_activity: false, order_return: nil)
    raise RefundError, "Payment is required" unless payment

    order = payment.order
    raise RefundError, "Order not found for payment" unless order

    if idempotency_key.blank?
      raise RefundError, "Idempotency key is required to initiate a refund"
    end

    if payment.cash?
      return {
        success: false,
        error: "This payment was collected in cash on delivery, so it can't be refunded through Razorpay. Refund the customer by UPI or bank transfer and record it.",
        status_code: :unprocessable_entity,
      }
    end

    refund_op, refusal = reserve_refund(payment: payment, order: order, amount: amount, reason: reason, actor: actor,
                                        idempotency_key: idempotency_key, log_activity: log_activity, order_return: order_return)
    return refusal if refusal

    refund_resp, failure = dispatch_refund(refund_op: refund_op, payment: payment, order: order, reason: reason)
    return failure if failure

    record_gateway_outcome(refund_op: refund_op, refund_resp: refund_resp, payment: payment, order: order, actor: actor, reason: reason)
  end

  # PHASE 1: Durable local intent & reservation under strict global lock order (Order first, then Payment).
  # Returns [refund_op, nil] to go on to the gateway, or [nil, result] when the refund stops here.
  # rubocop:todo Metrics/MethodLength
  def self.reserve_refund(payment:, order:, amount:, reason:, actor:, idempotency_key:, log_activity:, order_return: nil)
    refund_op = nil

    order.with_lock do
      payment.with_lock do
        # 1. Idempotency check with existing key
        existing_op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
        if existing_op.present?
          refund_op, result = resume_existing_intent(existing_op, payment: payment, order: order, amount: amount,
                                                     idempotency_key: idempotency_key)
          return [nil, result] if result
        end

        if refund_op.blank?
          refusal = refund_refusal(payment)
          return [nil, refusal] if refusal

          amount = BigDecimal(amount.to_s).round(2, BigDecimal::ROUND_HALF_UP)
          if amount <= 0
            return [nil, { success: false, error: "Refund amount must be greater than zero", status_code: :unprocessable_entity }]
          end

          already_refunded = payment.total_refunded_amount
          already_reserved = payment.total_reserved_refund_amount
          available_balance = [payment.amount - (already_refunded + already_reserved), BigDecimal("0.0")].max

          if amount > available_balance
            return [nil, {
              success: false,
              error: "Refund amount (₹#{amount}) exceeds remaining refundable balance (₹#{available_balance})",
              status_code: :unprocessable_entity,
            },]
          end

          refund_op = payment.refund_operations.create!(
            amount: amount,
            currency: payment.currency,
            status: "submitted",
            idempotency_key: idempotency_key,
            requested_by: actor,
            reason: reason,
            order_return: order_return
          )

          log_refund_activity(refund_op, payment: payment, order: order, actor: actor, reason: reason) if log_activity
        end
      end
    end

    [refund_op, nil]
  end
  # rubocop:enable Metrics/MethodLength

  # A retry with a key already used. Returns [refund_op, nil] to send a rate-limited intent again,
  # [nil, result] to answer from the earlier intent, or [nil, nil] for any other state, which goes
  # on to reserve a new intent.
  # rubocop:todo Metrics/MethodLength
  def self.resume_existing_intent(existing_op, payment:, order:, amount:, idempotency_key:)
    if amount.present?
      req_amount = BigDecimal(amount.to_s).round(2, BigDecimal::ROUND_HALF_UP)
      if existing_op.amount != req_amount
        return [nil, {
          success: false,
          error: "Idempotency key '#{idempotency_key}' was already registered with amount ₹#{existing_op.amount}; cannot alter amount to ₹#{req_amount} on retry.",
          status_code: :unprocessable_entity,
        },]
      end
    end

    if existing_op.processed?
      [nil, {
        success: true,
        refund_operation: existing_op,
        payment: payment,
        order: order,
        is_reused: true,
        status_code: :ok,
      },]
    elsif existing_op.rate_limited?
      # Controlled retry of previously rate-limited intent reusing the original intent record
      existing_op.mark_submitted!
      [existing_op, nil]
    elsif existing_op.submitted?
      [nil, {
        success: false,
        error: "Refund intent #{idempotency_key} is currently in-flight. Do not submit duplicate refund.",
        status_code: :conflict,
      },]
    elsif existing_op.reconciliation_needed?
      [nil, {
        success: false,
        error: "Refund intent #{idempotency_key} is currently pending gateway reconciliation. Do not submit duplicate refund.",
        status_code: :conflict,
      },]
    elsif existing_op.failed?
      [nil, {
        success: false,
        error: "Refund intent #{idempotency_key} previously failed: #{existing_op.last_error}. Please use a new intent.",
        status_code: :unprocessable_entity,
      },]
    else
      [nil, nil]
    end
  end
  # rubocop:enable Metrics/MethodLength

  # Why the payment can't take a new refund, or nil when it can.
  def self.refund_refusal(payment)
    # Hard Refund Blocking Guard:
    if payment.financial_discrepancy? || payment.refund_operations.exists?(financial_discrepancy: true)
      return {
        success: false,
        error: "Payment has an active financial discrepancy (over-refund or allocation conflict). Automatic refunds are blocked pending manual administrative resolution.",
        status_code: :unprocessable_entity,
      }
    end

    unless payment.completed? || payment.status == "partially_refunded" || payment.status == "refunded"
      {
        success: false,
        error: "Only completed payments can be refunded (current status: #{payment.status})",
        status_code: :unprocessable_entity,
      }
    end
  end

  def self.log_refund_activity(refund_op, payment:, order:, actor:, reason:)
    ActivityEvent.record!(
      action: "payment.refunded",
      actor: actor,
      subject: payment,
      store: order.organization,
      metadata: {
        amount: ActivityEvent.money(refund_op.amount),
        currency: refund_op.currency,
        reason: reason.presence,
        order_number: order.order_number,
        refund_operation_id: refund_op.id,
      }.compact
    )
  end

  # PHASE 2: Remote Gateway HTTP Dispatch OUTSIDE database row locks.
  # Returns [gateway_response, nil], or [nil, result] when the gateway refused or gave no clear answer.
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.dispatch_refund(refund_op:, payment:, order:, reason:)
    amount_paise = Inr.to_paise(refund_op.amount)

    begin
      gateway = RazorpayGateway.for_store(order.organization)
      # Nothing has been sent to Razorpay yet, so a missing configuration is a definite failure.
      raise RazorpayGateway::ConfigurationError.new("Payment gateway is not configured", http_code: 422) if gateway.nil?
      refund_notes = {
        "refund_reason" => reason || "Refund initiated",
        "idempotency_key" => refund_op.idempotency_key,
      }

      refund_resp = gateway.refund_payment(
        payment_id: payment.gateway_payment_id || payment.payment_reference,
        amount_paise: amount_paise,
        notes: refund_notes,
        idempotency_key: refund_op.idempotency_key
      )
      [refund_resp, nil]
    rescue RazorpayGateway::RateLimitedError => e
      # HTTP 429: Transient rate limit throttling.
      # DO NOT mark failed! Preserve intent and allow controlled retry with the same key.
      record_after_dispatch(refund_op, payment, order) { refund_op.mark_rate_limited!(e.message) }
      Rails.logger.warn("[RefundService] Gateway rate limit for refund_op #{refund_op.id}: #{e.message}")
      [nil, {
        success: false,
        error: "Payment gateway rate limit exceeded. Please retry with the same idempotency key.",
        status_code: :too_many_requests,
        retryable: true,
      },]
    rescue RazorpayGateway::ClientError => e
      # Definitive 4xx client rejection (400, 401, 403, 404, 422): non-execution is established.
      # Mark failed and release reservation.
      record_after_dispatch(refund_op, payment, order) { refund_op.mark_failed!(e.message, e.respond_to?(:error_data) ? (e.error_data || {}) : {}) }
      [nil, {
        success: false,
        error: e.message,
        status_code: :unprocessable_entity,
      },]
    rescue RazorpayGateway::GatewayTimeoutError,
           RazorpayGateway::ConflictError,
           RazorpayGateway::ServerError,
           RazorpayGateway::NetworkTimeoutError,
           RazorpayGateway::MalformedResponseError,
           Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError => e
      # Ambiguous gateway outcome (408 timeout, 409 conflict, 5xx server error, network drop, malformed 2xx body).
      # PRESERVE reservation via reconciliation_needed. Never release reservation on ambiguous response.
      record_after_dispatch(refund_op, payment, order) { refund_op.mark_reconciliation_needed!(e.message) }
      Rails.logger.error("[RefundService] Gateway uncertainty for refund_op #{refund_op.id}: #{e.message}")
      [nil, {
        success: false,
        error: "Refund request encountered gateway uncertainty. Status is marked for reconciliation; do not retry blindly.",
        status_code: :service_unavailable,
      },]
    rescue RazorpayGateway::GatewayError => e
      if e.respond_to?(:http_code) && [400, 401, 403, 404, 422].include?(e.http_code)
        record_after_dispatch(refund_op, payment, order) { refund_op.mark_failed!(e.message, e.respond_to?(:error_data) ? (e.error_data || {}) : {}) }
        [nil, {
          success: false,
          error: e.message,
          status_code: :unprocessable_entity,
        },]
      else
        record_after_dispatch(refund_op, payment, order) { refund_op.mark_reconciliation_needed!(e.message) }
        Rails.logger.error("[RefundService] Gateway error uncertainty for refund_op #{refund_op.id}: #{e.message}")
        [nil, {
          success: false,
          error: "Refund request encountered gateway error. Status marked for reconciliation; do not retry blindly.",
          status_code: :service_unavailable,
        },]
      end
    rescue StandardError => e
      record_after_dispatch(refund_op, payment, order) { refund_op.mark_reconciliation_needed!(e.message) }
      Rails.logger.error("[RefundService] Unexpected exception during refund dispatch for refund_op #{refund_op.id}: #{e.message}")
      Rails.error.report(e, handled: true, context: { refund_operation_id: refund_op.id })
      [nil, {
        success: false,
        error: "An unexpected error occurred during refund execution. Refund is marked for reconciliation.",
        status_code: :internal_server_error,
      },]
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Writes what a failed gateway call means for the refund, under the same locks as the other
  # writers (order, then payment, then the refund) and on the refund as it is now. The call ran
  # outside any lock, and Razorpay's webhook may have settled the refund while it was in flight;
  # the in-memory copy still says "submitted", and saving it would put a processed refund back to
  # needing reconciliation. The model's transitions refuse to leave "processed".
  def self.record_after_dispatch(refund_op, payment, order, &block)
    order.with_lock { payment.with_lock { refund_op.with_lock(&block) } }
  end
  private_class_method :record_after_dispatch

  # PHASE 3: Outcome Persistence under strict lock ordering (Order first, then Payment)
  # Inspect actual refund entity status from the gateway contract!
  # rubocop:todo Metrics/MethodLength
  def self.record_gateway_outcome(refund_op:, refund_resp:, payment:, order:, actor:, reason:)
    gateway_status = (refund_resp.respond_to?(:status) ? refund_resp.status : (refund_resp["status"] || refund_resp[:status])).to_s.downcase
    gateway_refund_id = (refund_resp.respond_to?(:id) ? refund_resp.id : (refund_resp["id"] || refund_resp[:id])).to_s
    gateway_resp_h = refund_resp.respond_to?(:to_h) ? refund_resp.to_h : (refund_resp.is_a?(Hash) ? refund_resp : refund_resp.as_json)

    if gateway_status == "processed"
      # Definitive completion
      apply_refund_success!(
        refund_op: refund_op,
        gateway_refund_id: gateway_refund_id,
        gateway_response: gateway_resp_h,
        actor: actor,
        reason: reason
      )

      {
        success: true,
        refund_operation: refund_op.reload,
        payment: payment.reload,
        order: order.reload,
        is_reused: false,
        status: "processed",
        status_code: :ok,
      }
    elsif %w[pending created queued].include?(gateway_status)
      record_pending_refund(refund_op, gateway_refund_id: gateway_refund_id, gateway_resp_h: gateway_resp_h,
                                       gateway_status: gateway_status, payment: payment, order: order, actor: actor)

      {
        success: true,
        refund_operation: refund_op.reload,
        payment: payment.reload,
        order: order.reload,
        is_reused: false,
        status: "pending",
        status_code: :accepted,
      }
    elsif gateway_status == "failed"
      # Gateway explicitly returned 2xx response but entity status is failed
      refund_op.mark_failed!("Gateway refund marked failed", gateway_resp_h)
      {
        success: false,
        error: "Gateway refund marked failed",
        status_code: :unprocessable_entity,
      }
    else
      # Unknown status: treat as ambiguous, preserve reservation
      refund_op.mark_reconciliation_needed!("Unexpected gateway refund status: #{gateway_status}")
      {
        success: false,
        error: "Refund returned ambiguous status: #{gateway_status}. Marked for reconciliation.",
        status_code: :service_unavailable,
      }
    end
  end
  # rubocop:enable Metrics/MethodLength

  # Gateway accepted request, but settlement/completion is pending.
  # Retain status 'submitted' to preserve reservation until refund.processed webhook arrives!
  def self.record_pending_refund(refund_op, gateway_refund_id:, gateway_resp_h:, gateway_status:, payment:, order:, actor:)
    order.with_lock do
      payment.with_lock do
        refund_op.reload
        refund_op.update!(
          gateway_refund_id: gateway_refund_id,
          gateway_response: gateway_resp_h
        )

        order.record_fulfillment_event!(
          event_type: "refund_initiated",
          to_status: order.status,
          actor: actor,
          notes: "Refund accepted by gateway and pending settlement (#{gateway_refund_id})",
          metadata: {
            "refund_id" => gateway_refund_id,
            "amount" => refund_op.amount.to_s,
            "status" => gateway_status,
          }
        )
      end
    end
  end
  private_class_method :reserve_refund, :resume_existing_intent, :refund_refusal, :log_refund_activity,
                       :dispatch_refund, :record_gateway_outcome, :record_pending_refund

  # Sends a rate-limited refund again with its own key and amount (RefundReconciliationService,
  # once Razorpay is known to have no record of it).
  def self.resubmit(refund_op)
    process_refund(payment: refund_op.payment, amount: refund_op.amount, reason: refund_op.reason,
                   actor: refund_op.requested_by, idempotency_key: refund_op.idempotency_key,
                   order_return: refund_op.order_return)
  end

  # The owner closes a refund Razorpay never confirmed, after checking the Razorpay dashboard: it
  # becomes failed and its amount is free to refund again. Only for a refund with no Razorpay id
  # that is rate limited or awaiting reconciliation, and only once Razorpay's list of the
  # payment's refunds shows nothing with its key. Returns { success:, error:, status_code: }.
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.mark_failed_by_owner!(refund_op, actor:)
    unless refund_op.gateway_refund_id.nil? && (refund_op.rate_limited? || refund_op.reconciliation_needed?)
      return { success: false, error: "Only a refund Razorpay never confirmed can be marked failed", status_code: :unprocessable_entity }
    end

    payment = refund_op.payment
    order = payment.order
    gateway = RazorpayGateway.for_store(order.organization)
    return { success: false, error: "Razorpay isn't set up for this store, so the refund can't be checked", status_code: :unprocessable_entity } unless gateway&.configured?

    listing = gateway.fetch_all_payment_refunds(payment_id: payment.gateway_payment_id)
    unless listing.complete
      return { success: false, error: "Couldn't read all of Razorpay's refunds for this payment. Try again later.", status_code: :unprocessable_entity }
    end
    if listing.items.any? { |item| item.dig("notes", "idempotency_key") == refund_op.idempotency_key || item["idempotency_key"] == refund_op.idempotency_key }
      return { success: false, error: "Razorpay has this refund. Check it again instead of marking it failed.", status_code: :unprocessable_entity }
    end

    order.with_lock do
      payment.with_lock do
        refund_op.with_lock do
          unless refund_op.gateway_refund_id.nil? && (refund_op.rate_limited? || refund_op.reconciliation_needed?)
            return { success: false, error: "The refund changed while it was being checked. Reload and try again.", status_code: :conflict }
          end

          refund_op.update!(claim_token: nil, claim_expires_at: nil, next_reconciliation_at: nil)
          refund_op.mark_failed!("Marked failed by the store owner: Razorpay has no record of it")
          ActivityEvent.record!(action: "refund.marked_failed", actor: actor, subject: refund_op, store: order.organization,
                                metadata: { amount: ActivityEvent.money(refund_op.amount), order_number: order.order_number })
        end
      end
    end
    { success: true, status_code: :ok }
  rescue RazorpayGateway::GatewayError => e
    { success: false, error: "Couldn't reach Razorpay to check the refund: #{e.message}", status_code: :service_unavailable }
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Refunds a payment the way it was paid: one collected in cash on delivery is refunded by the
  # owner, who records how (refund_method, reference); any other goes back through Razorpay.
  def self.issue(payment:, amount:, idempotency_key:, actor:, reason: nil, refund_method: nil, reference: nil, log_activity: false)
    if payment.cash?
      record_manual_refund(payment: payment, amount: amount, refund_method: refund_method, reference: reference, reason: reason,
                           actor: actor, idempotency_key: idempotency_key, log_activity: log_activity)
    else
      process_refund(payment: payment, amount: amount, reason: reason, actor: actor,
                     idempotency_key: idempotency_key, log_activity: log_activity)
    end
  end

  # Records a refund the store paid the customer itself, for a payment collected in cash on
  # delivery (Razorpay never had the money). The store sends it by UPI, bank transfer or cash
  # and records how, with the transfer's reference. The refund is settled at once, with the same
  # balance checks, credit note, order and payment status, timeline entry and customer email as
  # a Razorpay refund, all in one transaction under the order and payment row locks.
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.record_manual_refund(payment:, amount:, refund_method:, reference: nil, reason: nil, actor: nil, idempotency_key:, log_activity: false, order_return: nil)
    raise RefundError, "Payment is required" unless payment
    raise RefundError, "Idempotency key is required to record a refund" if idempotency_key.blank?

    unless payment.cash?
      return { success: false, error: "Only a payment collected in cash on delivery is refunded by hand", status_code: :unprocessable_entity }
    end
    unless RefundOperation::MANUAL_REFUND_METHODS.include?(refund_method.to_s)
      return { success: false, error: "Say how the customer was refunded: UPI, bank transfer or cash", status_code: :unprocessable_entity }
    end

    reference = reference.to_s.strip.presence
    if reference && reference.length > 100
      return { success: false, error: "Reference is too long (maximum 100 characters)", status_code: :unprocessable_entity }
    end

    order = payment.order
    amount = BigDecimal(amount.to_s).round(2, BigDecimal::ROUND_HALF_UP)

    ActiveRecord::Base.transaction do
      order.with_lock do
        payment.with_lock do
          existing_op = payment.refund_operations.find_by(idempotency_key: idempotency_key)
          if existing_op
            return { success: true, refund_operation: existing_op, payment: payment, order: order, is_reused: true, status_code: :ok } if existing_op.processed?

            return { success: false, error: "Refund #{idempotency_key} was already recorded and is #{existing_op.status.humanize(capitalize: false)}", status_code: :conflict }
          end

          if payment.financial_discrepancy? || payment.refund_operations.exists?(financial_discrepancy: true)
            return { success: false, error: "This payment has a refund discrepancy the store owner must resolve first", status_code: :unprocessable_entity }
          end
          unless payment.status.in?(%w[completed partially_refunded])
            return { success: false, error: "Only completed payments can be refunded (current status: #{payment.status})", status_code: :unprocessable_entity }
          end
          return { success: false, error: "Refund amount must be greater than zero", status_code: :unprocessable_entity } unless amount.positive?

          available = payment.remaining_refundable_amount
          if amount > available
            return { success: false, error: "Refund amount (#{Inr.format(amount)}) exceeds what's left to refund (#{Inr.format(available)})", status_code: :unprocessable_entity }
          end

          refund_op = payment.refund_operations.create!(
            amount: amount, currency: payment.currency, status: "requested", idempotency_key: idempotency_key,
            requested_by: actor, reason: reason, refund_method: refund_method.to_s, external_reference: reference,
            order_return: order_return
          )
          if log_activity
            ActivityEvent.record!(
              action: "payment.refund_recorded", actor: actor, subject: payment, store: order.organization,
              metadata: { amount: ActivityEvent.money(amount), refund_method: refund_method.to_s, reference: reference,
                          reason: reason.presence, order_number: order.order_number, refund_operation_id: refund_op.id, }.compact
            )
          end

          apply_refund_success!(
            refund_op: refund_op, gateway_refund_id: nil,
            gateway_response: { "refund_method" => refund_method.to_s, "reference" => reference }.compact,
            actor: actor, reason: reason
          )
          { success: true, refund_operation: refund_op.reload, payment: payment.reload, order: order.reload, is_reused: false, status: "processed", status_code: :ok }
        end
      end
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Authoritative, idempotent side-effect execution:
  # Guarantees state transition, payment/order status updates, fulfillment audit event,
  # and customer notification happen EXACTLY ONCE.
  # rubocop:todo Metrics/MethodLength
  def self.apply_duplicate_refund!(payment, refund_op, gateway_refund_id, gateway_response, actor, reason)
    order = payment.order
    total_refunded = payment.total_refunded_amount
    fully_refunded = total_refunded >= payment.amount

    payment.assign_attributes(
      financial_discrepancy: payment.financial_discrepancy || total_refunded > payment.amount,
      requires_manual_review: fully_refunded ? false : payment.requires_manual_review,
      gateway_response: payment.gateway_response.to_h.merge("refund" => gateway_response)
    )
    payment.record_refund!(fully_refunded ? :refunded : :partially_refunded)

    order.record_fulfillment_event!(
      event_type: "note_added",
      to_status: order.status,
      actor: actor || refund_op.requested_by,
      notes: reason || refund_op.reason || "Duplicate payment refunded",
      metadata: {
        "duplicate_payment_refund" => true,
        "payment_id" => payment.id,
        "refund_id" => gateway_refund_id,
        "amount" => refund_op.amount.to_s,
        "fully_refunded" => fully_refunded,
        "refund_operation_id" => refund_op.id,
      }
    )

    Notifications.deliver_later("refund_processed", refund_op)
    true
  end
  # rubocop:enable Metrics/MethodLength

  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.apply_refund_success!(refund_op:, gateway_refund_id:, gateway_response:, actor: nil, reason: nil)
    payment = refund_op.payment
    order = payment.order

    order.with_lock do
      payment.with_lock do
        refund_op.reload
        # Idempotent guard: side effects execute only once
        return false if refund_op.processed?

        refund_op.mark_processed!(gateway_refund_id, gateway_response)

        # A duplicate payment was never part of the invoiced order: refunding it settles the
        # duplicate only. It must not change the order's payment state or issue a credit note.
        if payment.duplicate?
          return apply_duplicate_refund!(payment, refund_op, gateway_refund_id, gateway_response, actor, reason)
        end

        # GST credit note against the order's tax invoice (same transaction, gapless numbering).
        CreditNoteIssuer.issue_for_refund!(refund_op)

        total_refunded = payment.total_refunded_amount
        is_over_refund = total_refunded > payment.amount
        is_full_refund = total_refunded == payment.amount

        review_reason = nil
        if is_over_refund
          new_payment_status = "partially_refunded" # NEVER mark refunded if over-refunded
          new_order_payment_status = "partially_refunded"
          payment.financial_discrepancy = true
          review_reason = "Refunds exceed the payment by #{Inr.format(total_refunded - payment.amount)}"
          # rubocop:disable Rails/SkipsModelValidations
          refund_op.update_columns(
            financial_discrepancy: true,
            discrepancy_amount: total_refunded - payment.amount
          )
          # rubocop:enable Rails/SkipsModelValidations
        else
          new_payment_status = is_full_refund ? "refunded" : "partially_refunded"
          new_order_payment_status = is_full_refund ? "refunded" : "partially_refunded"

          # Check for allocation conflict: provider confirmed success consumed headroom actively locked by in-flight reservations
          prospective_reserved = payment.total_reserved_refund_amount
          overcommitment = [0, total_refunded + prospective_reserved - payment.amount].max
          if overcommitment > 0
            payment.financial_discrepancy = true
            review_reason = "Refunds in progress exceed the payment by #{Inr.format(overcommitment)}"
          end
        end

        payment.gateway_response = payment.gateway_response.to_h.merge("refund" => gateway_response)
        payment.record_refund!(new_payment_status.to_sym) # saves financial_discrepancy too
        order.record_refund!(new_order_payment_status.to_sym)
        newly_flagged_for_review = review_reason.present? &&
                                   order.flag_payment_review!(reason: review_reason, actor: actor || :system, metadata: { "refund_operation_id" => refund_op.id })
        Notifications.deliver_later("staff_payment_review", order, reason: "refund_discrepancy") if newly_flagged_for_review

        unless order.order_fulfillment_events.where(event_type: "refund_completed").exists?(["metadata->>'refund_operation_id' = ?", refund_op.id.to_s])
          order.record_fulfillment_event!(
            event_type: "refund_completed",
            to_status: order.status,
            actor: actor || refund_op.requested_by,
            notes: reason || refund_op.reason,
            metadata: {
              "refund_id" => gateway_refund_id,
              "amount" => refund_op.amount.to_s,
              "is_full_refund" => is_full_refund,
              "payment_status" => new_order_payment_status,
              "refund_operation_id" => refund_op.id,
            }
          )
        end

        # Transactional Outbox: Persist side-effect notification intent in the SAME database transaction
        recipient_email = order.customer_email.presence || order.user&.email_address
        if recipient_email.present? && !recipient_email.end_with?("@anonymized.local") && recipient_email != "anonymized@deleted.local"
          NotificationDelivery.find_or_create_by!(
            notification_type: "refund_processed",
            record_type: "RefundOperation",
            record_id: refund_op.id
          ) do |nd|
            nd.recipient = recipient_email
            nd.metadata = {
              "order_id" => order.id,
              "order_number" => order.order_number,
              "payment_id" => payment.id,
              "gateway_refund_id" => gateway_refund_id,
              "amount" => refund_op.amount.to_s,
            }
          end
        end

        # Immediate dispatch after commit; the outbox row above lets RecoverStalledNotificationsJob
        # deliver it if this process dies before the job is enqueued.
        Notifications.deliver_later("refund_processed", refund_op)

        true
      end
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
end
