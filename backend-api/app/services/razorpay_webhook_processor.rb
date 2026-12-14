# frozen_string_literal: true

# Applies a Razorpay webhook event to the payment it is about. The webhook is the authoritative
# payment signal, so everything one event does happens in a single database transaction: claim
# the event id (a repeat delivery is recognised and skipped), lock the Order and then the
# Payment (always in that order), and apply the change. If anything raises, the transaction
# rolls back, the event is not recorded as handled, and Razorpay's retry can succeed.
#
# Events handled: payment.captured and order.paid (confirm the order, after checking id, amount
# and currency), payment.authorized (queue a capture), payment.failed, refund.processed and
# refund.failed. Any other event type is recorded as "ignored_event_type" and acknowledged.
#
# The result is what to tell Razorpay. It only reads the HTTP status, but the body names what
# was done, for the logs.
class RazorpayWebhookProcessor
  Result = Struct.new(:status, :event_id, keyword_init: true) do
    def body = { status: status, event_id: event_id }.compact
  end

  # What PaymentConfirmation.apply! did, as recorded on the PaymentEvent.
  CONFIRMATION_STATUSES = {
    confirmed: "completed",
    requires_review: "requires_review",
    already_completed: "already_completed",
    duplicate: "duplicate_payment",
  }.freeze

  # A captured payment that doesn't match what we expected; `status` is what the PaymentEvent records.
  Mismatch = Struct.new(:reason, :status)

  def self.call(event)
    new(event).call
  end

  def initialize(event)
    @event = event
  end

  def call
    return Result.new(status: "ignored") unless @event.about_a_payment?

    @payment = find_payment
    return Result.new(status: "order_not_found") unless @payment

    ActiveRecord::Base.transaction { process }
  end

  private

  # By Razorpay's payment id first: one gateway order can carry a second, duplicate payment,
  # which has no gateway order of its own here.
  def find_payment
    payment = Payment.find_by(gateway_payment_id: @event.gateway_payment_id) if @event.gateway_payment_id.present?
    payment || (Payment.find_by(payment_reference: @event.gateway_order_id) if @event.gateway_order_id.present?)
  end

  # The event is recorded only once the order and the payment are locked, in that order. Its row
  # refers to the payment, and inserting it locks the payment row; done first, it would hold the
  # payment while waiting for the order, against checkout verification holding the order while
  # waiting for the payment: a deadlock.
  def process
    order = @payment.order
    answer = nil
    order.with_lock do
      @payment.with_lock do
        @record = claim_event
        answer = @record ? apply_event(order) : Result.new(status: "already_processed", event_id: @event.id)
      end
    end
    answer || Result.new(status: "success", event_id: @event.id)
  end

  # Records the event under its unique id. Nil when it was already recorded by an earlier delivery.
  def claim_event
    body = @event.payload.deep_dup
    @payment.scrub_pii_hash!(body) if @payment.order&.user&.deleted?

    PaymentEvent.create!(event_id: @event.id, event_type: @event.type, payment: @payment, payload: body, status: "processing")
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
    raise unless e.is_a?(ActiveRecord::RecordNotUnique) || e.record&.errors&.of_kind?(:event_id, :taken)

    nil
  end

  # Applies the event. Returns a Result when Razorpay is told something other than "success"
  # (the event changed nothing or needed review), nil when it was applied.
  def apply_event(order)
    case @event.type
    when "payment.captured", "order.paid" then apply_capture(order)
    when "payment.authorized" then queue_capture
    when "payment.failed" then apply_failure
    when "refund.processed" then apply_refund_processed
    when "refund.failed" then apply_refund_failed
    else ignore_event_type
    end
  end

  # An event type this processor has no use for: kept for the record, and acknowledged so
  # Razorpay doesn't retry it.
  def ignore_event_type
    @record.update!(status: "ignored_event_type")
    nil
  end

  def apply_capture(order)
    # A replay or late duplicate of a capture already applied is a no-op, checked first so a
    # malformed duplicate can never flag an order that has been fulfilled.
    if PaymentConfirmation::PAID_PAYMENT_STATUSES.include?(@payment.status)
      return second_capture? ? apply_second_capture(order) : record("already_completed")
    end

    mismatch = capture_mismatch
    return flag_for_review(order, mismatch) if mismatch

    outcome = PaymentConfirmation.apply!(
      order: order,
      payment: @payment,
      gateway_payment_id: @event.gateway_payment_id,
      gateway_data: @record.payload,
      source: "webhook:#{@event.type}"
    )
    @record.update!(status: CONFIRMATION_STATUSES.fetch(outcome))
    nil
  end

  # The order is already paid and Razorpay reports another payment captured against it: the
  # customer's money was taken twice.
  def second_capture?
    @payment.gateway_payment_id.present? && @event.gateway_payment_id.present? &&
      @payment.gateway_payment_id != @event.gateway_payment_id &&
      @event.payment_entity["status"].in?([nil, "captured"])
  end

  # Recorded as a payment of its own, so it goes through the duplicate-payment flow: flagged to
  # the team and refunded (PaymentConfirmation).
  def apply_second_capture(order)
    paise = @event.payment_entity["amount"].to_i
    currency = @event.payment_entity["currency"].to_s.upcase
    unless paise.positive? && currency == @payment.currency.to_s.upcase
      return flag_for_review(order, Mismatch.new("Second capture with an unreadable amount or currency", "amount_mismatch"))
    end

    duplicate = order.payments.create!(
      provider: @payment.provider, amount: BigDecimal(paise) / 100, currency: currency,
      gateway_payment_id: @event.gateway_payment_id
    )
    @record.update!(payment: duplicate)
    PaymentConfirmation.apply_duplicate!(order, duplicate, @payment,
                                         @record.payload.to_h.merge("gateway_payment_id" => @event.gateway_payment_id))
    record(CONFIRMATION_STATUSES.fetch(:duplicate))
  end

  # The payment id, gateway order, amount and currency must all match what we hold.
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity
  def capture_mismatch
    entity = @event.payment_entity
    amount = entity["amount"]
    currency = entity["currency"].to_s.upcase
    expected_paise = Inr.to_paise(@payment.amount)
    expected_currency = @payment.currency.to_s.upcase

    if @event.gateway_order_id.present? && @payment.payment_reference.present? && @event.gateway_order_id != @payment.payment_reference
      Mismatch.new("Gateway order mismatch: expected #{@payment.payment_reference}, got #{@event.gateway_order_id}", "amount_mismatch")
    elsif @payment.gateway_payment_id.present? && @event.gateway_payment_id.present? && @payment.gateway_payment_id != @event.gateway_payment_id
      Mismatch.new("Gateway payment id mismatch: expected #{@payment.gateway_payment_id}, got #{@event.gateway_payment_id}", "amount_mismatch")
    elsif amount.blank? || amount.to_i != expected_paise
      Mismatch.new("Amount mismatch: expected #{expected_paise}, got #{amount.inspect}", "amount_mismatch")
    elsif currency.blank? || currency != expected_currency
      Mismatch.new("Currency mismatch: expected #{expected_currency}, got #{currency.presence.inspect}", "currency_mismatch")
    elsif entity["status"].present? && entity["status"] != "captured"
      Mismatch.new("Unexpected payment status '#{entity['status']}' on #{@event.type}", "amount_mismatch")
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity

  def flag_for_review(order, mismatch)
    order.flag_payment_review!(reason: mismatch.reason, metadata: { "payment_id" => @payment.id, "source" => "webhook", "event" => @event.type })
    @payment.update!(
      gateway_payment_id: @payment.gateway_payment_id.presence || @event.gateway_payment_id,
      gateway_response: @payment.gateway_response.to_h.merge("mismatch" => mismatch.reason, "mismatch_event" => @record.payload)
    )
    Notifications.deliver_later("payment_requires_review", order, payment_id: @payment.id)
    Notifications.deliver_later("staff_payment_review", order, reason: "payment_mismatch")
    record(mismatch.status)
  end

  # Manual-capture accounts: the capture is a gateway call, so it runs in a job, not under
  # these locks. The payment.captured event it causes confirms the order.
  def queue_capture
    if @payment.pending?
      CapturePaymentJob.perform_later(@payment.id, @event.gateway_payment_id)
      @record.update!(status: "capture_enqueued")
    else
      @record.update!(status: "ignored_not_pending")
    end
    nil
  end

  def apply_failure
    # A failure that arrives after the payment completed or was refunded must not undo it.
    return record("preserved_completed_state") if @payment.completed? || @payment.refunded? || @payment.partially_refunded?

    # The order stays open for a retry; its stock is not released.
    @payment.mark_failed!(@event.payment_entity["error_description"], @record.payload)
    @record.update!(status: "failed")
    Notifications.deliver_later("payment_failed", @payment)
    nil
  end

  def apply_refund_processed
    refund = @event.refund_entity
    refund_op = find_refund_operation(refund)

    if refund_op
      refund_op.record_gateway_observation!("processed")
      RefundService.apply_refund_success!(
        refund_op: refund_op,
        gateway_refund_id: refund["id"],
        gateway_response: @record.payload,
        reason: (refund["notes"] || {})["refund_reason"].presence || "Webhook refund.processed"
      )
    else
      # A refund made in Razorpay's dashboard: recorded against the payment after its amount is checked.
      PaymentRefundAuditService.ingest_external_refund!(@payment, refund)
    end

    @record.update!(status: "completed")
    nil
  end

  def apply_refund_failed
    refund = @event.refund_entity
    refund_op = find_refund_operation(refund)

    if refund_op.nil?
      PaymentRefundAuditService.ingest_external_refund!(@payment, refund)
      @record.update!(status: "failed")
    else
      refund_op.record_gateway_observation!("failed")
      if refund_op.processed?
        @record.update!(status: "preserved_processed_state")
      else
        refund_op.mark_failed!(refund["error_description"] || "Gateway refund failed", @record.payload)
        @record.update!(status: "failed")
      end
    end
    nil
  end

  # The refund is found by Razorpay's refund id, or else by the idempotency key we sent with it.
  def find_refund_operation(refund)
    notes = refund["notes"] || {}
    @payment.find_refund_operation(
      gateway_refund_id: refund["id"],
      idempotency_key: notes["idempotency_key"].presence || refund["idempotency_key"].presence
    )
  end

  # Records what became of the event and tells Razorpay.
  def record(status)
    @record.update!(status: status)
    Result.new(status: status)
  end
end
