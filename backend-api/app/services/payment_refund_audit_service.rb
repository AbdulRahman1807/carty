# app/services/payment_refund_audit_service.rb
# frozen_string_literal: true

# rubocop:disable Rails/SkipsModelValidations
class PaymentRefundAuditService
  class MalformedGatewayPayloadError < StandardError; end

  # Validates external refund payload against strict provider contract
  def self.validate_and_sanitize_gateway_refund_payload!(payment, gateway_item)
    refund_id  = gateway_item["id"].to_s
    payment_id = gateway_item["payment_id"].to_s
    currency   = gateway_item["currency"].to_s.upcase
    amount_raw = gateway_item["amount"]

    # 1. Gateway Refund ID validation (alphanumeric and underscores)
    unless refund_id.match?(/\Arfnd_[a-zA-Z0-9_]+\z/)
      raise MalformedGatewayPayloadError, "Invalid gateway refund ID format: #{refund_id.inspect}"
    end

    # 2. Exact payment ID cross-check
    if payment_id.present? && payment.gateway_payment_id.present? && payment_id != payment.gateway_payment_id
      raise MalformedGatewayPayloadError, "Payload payment_id mismatch: expected #{payment.gateway_payment_id}, got #{payment_id}"
    end

    # 3. Currency match (if currency is present in payload)
    if currency.present? && payment.currency.present? && currency != payment.currency.upcase
      raise MalformedGatewayPayloadError, "Currency mismatch: expected #{payment.currency}, got #{currency}"
    end

    # 4. Valid positive integer paise amount
    unless amount_raw.is_a?(Integer) && amount_raw > 0
      raise MalformedGatewayPayloadError, "Invalid paise amount: #{amount_raw.inspect}"
    end

    true
  end

  # Audits a single payment against Razorpay refunds list endpoint with atomic token budgeting
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.audit_payment!(payment:, anchor_to: nil, max_pages: 5, limit: 100)
    gateway = RazorpayGateway.for_store(payment.order&.organization)
    unless gateway&.configured?
      return RazorpayGateway::PaginationResult.new(
        items: [],
        complete: false,
        item_count: 0,
        page_count: 0,
        safety_cap_reached: false,
        failure_reason: :gateway_unconfigured
      )
    end

    if payment.gateway_payment_id.blank?
      return RazorpayGateway::PaginationResult.new(
        items: [],
        complete: true,
        item_count: 0,
        page_count: 0,
        safety_cap_reached: false,
        failure_reason: nil
      )
    end

    seen_ids = Set.new
    deduped_items = []
    skip = 0
    anchor_timestamp = anchor_to || Time.current.to_i
    actual_pages = 0

    max_pages.times do |page_index|
      # Atomic pre-dispatch token consumption
      unless AuditRateLimiter.consume_token!
        return RazorpayGateway::PaginationResult.new(
          items: deduped_items,
          complete: false,
          item_count: deduped_items.size,
          page_count: actual_pages,
          safety_cap_reached: false,
          failure_reason: :budget_exhausted
        )
      end

      actual_pages = page_index + 1
      begin
        items = gateway.fetch_payment_refunds_page(payment_id: payment.gateway_payment_id, count: limit, skip: skip, to: anchor_timestamp)
      rescue StandardError => e
        # Transport failure or gateway error response - the token stays consumed
        return RazorpayGateway::PaginationResult.new(
          items: deduped_items,
          complete: false,
          item_count: deduped_items.size,
          page_count: actual_pages,
          safety_cap_reached: false,
          failure_reason: e.message
        )
      end

      items.each do |item|
        item_h = item.respond_to?(:to_h) ? item.to_h : item
        item_id = item_h["id"] || item_h[:id]
        if item_id.present? && seen_ids.add?(item_id)
          deduped_items << item_h
          begin
            ingest_external_refund!(payment, item_h)
          rescue MalformedGatewayPayloadError => e
            Rails.logger.warn("[PaymentRefundAuditService] Skipping malformed payload: #{e.message}")
          end
        end
      end

      if items.size < limit
        return RazorpayGateway::PaginationResult.new(
          items: deduped_items,
          complete: true,
          item_count: deduped_items.size,
          page_count: actual_pages,
          safety_cap_reached: false,
          failure_reason: nil
        )
      end

      skip += limit
    end

    # Max page cap reached with full final page
    RazorpayGateway::PaginationResult.new(
      items: deduped_items,
      complete: false,
      item_count: deduped_items.size,
      page_count: max_pages,
      safety_cap_reached: true,
      failure_reason: :max_page_cap_reached
    )
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Canonical Ingestion Flow
  # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
  def self.ingest_external_refund!(payment, gateway_item)
    validate_and_sanitize_gateway_refund_payload!(payment, gateway_item)

    gateway_id = gateway_item["id"].to_s
    gateway_status = gateway_item["status"].to_s.downcase
    amount = Inr.from_paise(gateway_item["amount"])
    notes = gateway_item["notes"] || {}

    order = payment.order

    order.with_lock do
      payment.with_lock do
        existing = payment.refund_operations.find_by(gateway_refund_id: gateway_id) ||
                   own_refund_awaiting_gateway_id(payment, notes["idempotency_key"])
        if existing.present?
          return sync_existing_external_refund!(existing, gateway_item)
        end

        # Prospective Ledger Math
        prospective_refunded = payment.total_refunded_amount + (gateway_status == "processed" ? amount : 0)
        prospective_reserved = payment.total_reserved_refund_amount + (%w[pending created queued].include?(gateway_status) ? amount : 0)
        actual_over_refund   = [0, prospective_refunded - payment.amount].max
        overcommitment       = [0, prospective_refunded + prospective_reserved - payment.amount].max

        case gateway_status
        when "processed"
          handle_processed_external_refund!(
            payment: payment, gateway_item: gateway_item, amount: amount,
            actual_over_refund: actual_over_refund, overcommitment: overcommitment, notes: notes
          )
        when "pending", "created", "queued"
          handle_pending_external_refund!(
            payment: payment, gateway_item: gateway_item, amount: amount,
            overcommitment: overcommitment, notes: notes
          )
        when "failed"
          handle_failed_external_refund!(payment: payment, gateway_item: gateway_item, amount: amount, notes: notes)
        else
          handle_unknown_external_refund!(payment: payment, gateway_item: gateway_item, amount: amount, notes: notes)
        end
      end
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/MethodLength


  # The store's own refund whose answer from Razorpay was lost (a timeout or 5xx): it has no
  # Razorpay id yet, and Razorpay lists it with the key RefundService put in its notes.
  def self.own_refund_awaiting_gateway_id(payment, idempotency_key)
    return nil if idempotency_key.blank?

    payment.refund_operations.find_by(idempotency_key: idempotency_key.to_s, gateway_refund_id: nil)
  end

  # rubocop:todo Metrics/MethodLength
  def self.sync_existing_external_refund!(existing, gateway_item)
    gateway_status = gateway_item["status"].to_s.downcase
    existing.update!(gateway_refund_id: gateway_item["id"].to_s) if existing.gateway_refund_id.nil?

    if existing.processed?
      # Idempotent no-op
      return existing
    end

    case gateway_status
    when "processed"
      existing.update_columns(last_gateway_status: "processed", last_gateway_observed_at: Time.current)
      RefundService.apply_refund_success!(
        refund_op: existing,
        gateway_refund_id: existing.gateway_refund_id,
        gateway_response: gateway_item,
        reason: existing.reason
      )
    when "failed"
      err = gateway_item.dig("error", "description") || "Gateway marked refund failed"
      existing.mark_failed!(err, gateway_item)
    else
      existing.update_columns(
        last_gateway_status: gateway_status,
        last_gateway_observed_at: Time.current
      )
      # Razorpay has it, so it is no longer awaiting reconciliation or a resend.
      existing.submit! if gateway_status.in?(%w[pending created queued]) && (existing.reconciliation_needed? || existing.rate_limited?)
    end
    existing
  end
  # rubocop:enable Metrics/MethodLength

  # rubocop:todo Metrics/MethodLength
  def self.handle_processed_external_refund!(payment:, gateway_item:, amount:, actual_over_refund:, overcommitment:, notes:)
    gateway_id = gateway_item["id"].to_s

    # Safe creation with collision detection at post-rollback boundary
    ext_op = safe_create_refund_operation!(
      payment: payment,
      amount: amount,
      status: "submitted",
      gateway_refund_id: gateway_id,
      notes: notes,
      gateway_item: gateway_item
    )
    return unless ext_op

    # Transition to processed via apply_refund_success!
    RefundService.apply_refund_success!(
      refund_op: ext_op,
      gateway_refund_id: gateway_id,
      gateway_response: gateway_item,
      reason: ext_op.reason
    )

    if actual_over_refund > 0
      ext_op.update_columns(financial_discrepancy: true, discrepancy_amount: actual_over_refund)
      payment.financial_discrepancy = true
      payment.record_refund!(:partially_refunded)
      payment.order.flag_payment_review!(reason: "A refund made outside the store exceeds the payment by #{Inr.format(actual_over_refund)}",
                                         metadata: { "refund_operation_id" => ext_op.id })
    elsif overcommitment > 0
      payment.update_columns(financial_discrepancy: true)
      payment.order.flag_payment_review!(reason: "A refund made outside the store overcommits the payment by #{Inr.format(overcommitment)}",
                                         metadata: { "refund_operation_id" => ext_op.id })
    end

    ext_op
  end
  # rubocop:enable Metrics/MethodLength

  # rubocop:todo Metrics/MethodLength
  def self.handle_pending_external_refund!(payment:, gateway_item:, amount:, overcommitment:, notes:)
    gateway_id = gateway_item["id"].to_s
    gateway_item["status"].to_s.downcase

    ext_op = safe_create_refund_operation!(
      payment: payment,
      amount: amount,
      status: "submitted",
      gateway_refund_id: gateway_id,
      notes: notes,
      gateway_item: gateway_item,
      financial_discrepancy: overcommitment > 0,
      discrepancy_amount: overcommitment > 0 ? overcommitment : nil,
      requires_manual_review: overcommitment > 0,
      manual_review_reason: overcommitment > 0 ? "Pending external refund created overcommitment of ₹#{overcommitment}" : nil
    )
    return unless ext_op

    if overcommitment > 0
      payment.update_columns(financial_discrepancy: true)
      payment.order.flag_payment_review!(reason: "A pending refund made outside the store overcommits the payment by #{Inr.format(overcommitment)}",
                                         metadata: { "refund_operation_id" => ext_op.id })
    end

    ext_op
  end
  # rubocop:enable Metrics/MethodLength

  def self.handle_failed_external_refund!(payment:, gateway_item:, amount:, notes:)
    gateway_id = gateway_item["id"].to_s
    err = gateway_item.dig("error", "description") || "Gateway marked external refund failed"

    safe_create_refund_operation!(
      payment: payment,
      amount: amount,
      status: "failed",
      gateway_refund_id: gateway_id,
      notes: notes,
      gateway_item: gateway_item,
      last_error: err
    )
  end

  def self.handle_unknown_external_refund!(payment:, gateway_item:, amount:, notes:)
    gateway_id = gateway_item["id"].to_s
    gateway_status = gateway_item["status"].to_s.downcase

    safe_create_refund_operation!(
      payment: payment,
      amount: amount,
      status: "reconciliation_needed",
      gateway_refund_id: gateway_id,
      notes: notes,
      gateway_item: gateway_item,
      requires_manual_review: true,
      manual_review_reason: "Unknown gateway status: #{gateway_status}"
    )
  end

  # Safe operation creation with savepoint-protected collision persistence
  # rubocop:todo Metrics/MethodLength
  def self.safe_create_refund_operation!(payment:, amount:, status:, gateway_refund_id:, notes:, gateway_item:, **extra_attrs)
    RefundOperation.transaction(requires_new: true) do
      payment.refund_operations.create!(
        amount: amount,
        currency: gateway_item["currency"] || payment.currency,
        status: status,
        gateway_refund_id: gateway_refund_id,
        idempotency_key: "ext_rfnd_#{gateway_refund_id}",
        reason: notes["refund_reason"].presence || "External gateway dashboard refund (#{gateway_refund_id})",
        gateway_response: gateway_item,
        last_gateway_status: gateway_item["status"],
        last_gateway_observed_at: Time.current,
        observation_generation: 1,
        **extra_attrs
      )
    end
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
    is_collision = e.is_a?(ActiveRecord::RecordNotUnique) ||
                   (e.is_a?(ActiveRecord::RecordInvalid) && e.record&.errors&.of_kind?(:gateway_refund_id, :taken))

    raise unless is_collision

    # Uniqueness collision detected!
    existing_owner = RefundOperation.find_by(gateway_refund_id: gateway_refund_id)

    ReconciliationAnomalyRecorder.record!(
      gateway_refund_id: gateway_refund_id,
      existing_op_id: existing_owner&.id,
      existing_pay_id: existing_owner&.payment_id,
      conflicting_pay_id: payment.id,
      anomaly_type: "unique_gateway_refund_id_collision",
      reason: "Gateway refund ID #{gateway_refund_id} is already claimed by RefundOperation ##{existing_owner&.id}",
      details: { "error" => e.message, "timestamp" => Time.current.iso8601 }
    )

    nil
  end
  # rubocop:enable Metrics/MethodLength

  private_class_method :sync_existing_external_refund!,
                       :handle_processed_external_refund!,
                       :handle_pending_external_refund!,
                       :handle_failed_external_refund!,
                       :handle_unknown_external_refund!,
                       :safe_create_refund_operation!
end
# rubocop:enable Rails/SkipsModelValidations
