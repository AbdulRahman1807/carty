# app/services/refund_reconciliation_service.rb
# frozen_string_literal: true

# rubocop:disable Rails/SkipsModelValidations
class RefundReconciliationService
  LEASE_DURATION = 2.minutes
  MAX_LEASE_TOTAL_DURATION = 5.minutes

  # Sweeps and reconciles pending/ambiguous refund operations
  def self.reconcile_pending_operations!(limit: 50)
    reconciled_count = 0

    loop do
      claimed_op, claim_token, captured_generation = claim_next_candidate!
      break unless claimed_op

      begin
        process_claimed_operation!(claimed_op, claim_token, captured_generation)
        reconciled_count += 1
      rescue StandardError => e
        Rails.logger.error("[RefundReconciliationService] Error reconciling op ##{claimed_op.id}: #{e.message}")
        Rails.error.report(e, handled: true, context: { refund_operation_id: claimed_op.id })
        release_claim!(claimed_op, claim_token)
      end

      break if reconciled_count >= limit
    end

    reconciled_count
  end

  # Phase 1: Short claim transaction using FOR UPDATE SKIP LOCKED
  def self.claim_next_candidate!
    RefundOperation.transaction do
      candidate = RefundOperation.claimable_for_reconciliation
        .order("next_reconciliation_at ASC NULLS FIRST, id ASC")
        .lock("FOR UPDATE SKIP LOCKED")
        .first

      return nil unless candidate

      claim_token = SecureRandom.uuid
      now = Time.current

      candidate.update_columns(
        claim_token: claim_token,
        claim_started_at: now,
        claim_expires_at: now + LEASE_DURATION,
        last_reconciliation_attempted_at: now,
        reconciliation_attempts_count: candidate.reconciliation_attempts_count + 1
      )

      [candidate, claim_token, candidate.observation_generation]
    end
  end

  # Claims a specific refund operation for on-demand reconciliation
  def self.claim_specific_candidate!(candidate)
    candidate.with_lock do
      candidate.reload

      # Check if actively leased by another worker
      if candidate.claim_expires_at.present? && candidate.claim_expires_at > Time.current && candidate.claim_token.present?
        return nil
      end

      claim_token = SecureRandom.uuid
      now = Time.current

      candidate.update_columns(
        claim_token: claim_token,
        claim_started_at: now,
        claim_expires_at: now + LEASE_DURATION,
        last_reconciliation_attempted_at: now,
        reconciliation_attempts_count: candidate.reconciliation_attempts_count + 1
      )

      [candidate, claim_token, candidate.observation_generation]
    end
  end

  def self.reconcile_single_operation!(refund_op)
    claimed_op, claim_token, captured_generation = claim_specific_candidate!(refund_op)
    return :already_leased unless claimed_op

    begin
      process_claimed_operation!(claimed_op, claim_token, captured_generation)
    rescue StandardError => e
      Rails.logger.error("[RefundReconciliationService] Error reconciling single op ##{claimed_op.id}: #{e.message}")
      release_claim!(claimed_op, claim_token)
      raise
    end
  end

  # Phase 2 & 3: Network GET outside locks, then converge under canonical locks
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.process_claimed_operation!(refund_op, claim_token, captured_generation)
    # Phase 2: Gateway read outside database transactions and row locks
    gateway = RazorpayGateway.for_store(refund_op.payment.order.organization)
    unless gateway&.configured?
      release_claim!(refund_op, claim_token, retry_delay: 15.minutes)
      return :gateway_unconfigured
    end

    gateway_resp = nil
    gateway_status = nil

    begin
      if refund_op.gateway_refund_id.present?
        resp = gateway.fetch_refund(refund_op.gateway_refund_id)
        gateway_resp = resp.respond_to?(:to_h) ? resp.to_h : resp
        gateway_status = gateway_resp["status"].to_s.downcase
      else
        # If no gateway_refund_id exists yet, look up payment refunds
        res = gateway.fetch_all_payment_refunds(payment_id: refund_op.payment.gateway_payment_id)
        matching = res.items.find do |item|
          item["notes"]&.dig("idempotency_key") == refund_op.idempotency_key ||
            item["idempotency_key"] == refund_op.idempotency_key
        end

        if matching
          gateway_resp = matching
          gateway_status = matching["status"].to_s.downcase
        elsif !res.complete
          return retry_incomplete_listing(refund_op, claim_token, res.failure_reason)
        end
      end
    rescue RazorpayGateway::NetworkTimeoutError, RazorpayGateway::RateLimitedError => e
      Rails.logger.warn("[RefundReconciliationService] Transient error for op ##{refund_op.id}: #{e.message}")
      release_claim!(refund_op, claim_token, retry_delay: 5.minutes)
      return :transient_error
    rescue StandardError => e
      Rails.logger.error("[RefundReconciliationService] Gateway fetch error for op ##{refund_op.id}: #{e.message}")
      Rails.error.report(e, handled: true, context: { refund_operation_id: refund_op.id })
      release_claim!(refund_op, claim_token, retry_delay: 10.minutes)
      return :gateway_error
    end

    # A rate-limited refund never reached Razorpay, and Razorpay confirms it has nothing under
    # its key: send it again with the same key (RefundOperation#mark_rate_limited! set the wait).
    return resubmit!(refund_op, claim_token) if gateway_resp.nil? && refund_op.rate_limited?

    # Phase 3: State convergence under canonical locks
    converge_state!(refund_op, claim_token, captured_generation, gateway_resp, gateway_status)
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Razorpay's list of the payment's refunds could only partly be read, so a refund missing from
  # it proves nothing: it is neither sent again nor treated as unknown to Razorpay.
  def self.retry_incomplete_listing(refund_op, claim_token, reason)
    Rails.logger.warn("[RefundReconciliationService] Incomplete refund list for op ##{refund_op.id}: #{reason}")
    release_claim!(refund_op, claim_token, retry_delay: 5.minutes)
    alert_staff(refund_op) if refund_op.created_at < 10.minutes.ago
    :incomplete_listing
  end

  def self.resubmit!(refund_op, claim_token)
    released = RefundOperation.where(id: refund_op.id, claim_token: claim_token).update_all(claim_token: nil, claim_expires_at: nil)
    return :lease_mismatch if released.zero?

    RefundService.resubmit(refund_op.reload)
    :resubmitted
  end

  # Tells the store team, once per refund, that a refund needs a person: Razorpay failed it, or
  # it has been unresolved for 10 minutes. Sent after the surrounding transaction commits.
  def self.alert_staff(refund_op)
    return if NotificationDelivery.exists?(notification_type: "staff_refund_attention", record_type: "RefundOperation", record_id: refund_op.id)

    Notifications.deliver_later("staff_refund_attention", refund_op)
  end

  # Phase 3 Convergence
  def self.converge_state!(refund_op, claim_token, captured_generation, gateway_resp, gateway_status)
    order = refund_op.payment.order
    payment = refund_op.payment

    begin
      order.with_lock do
        payment.with_lock do
          refund_op.with_lock do
            refund_op.reload

            held_back = hold_back_outcome(refund_op, claim_token, captured_generation, gateway_status)
            return held_back if held_back

            apply_gateway_status!(refund_op, gateway_resp, gateway_status)
          end
        end
      end
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      raise unless gateway_refund_id_collision?(e)

      quarantine_collision!(refund_op, payment: payment, order: order, gateway_resp: gateway_resp, error: e)
    end
  end

  # Why this observation can't be applied yet (and what was done about it), or nil when it can.
  # rubocop:todo Metrics/MethodLength
  def self.hold_back_outcome(refund_op, claim_token, captured_generation, gateway_status)
    # Validate lease ownership
    unless refund_op.claim_token == claim_token
      Rails.logger.warn("[RefundReconciliationService] Lease stolen or expired for op ##{refund_op.id}; aborting convergence")
      return :lease_mismatch
    end

    # Validate monotonic observation generation freshness
    if refund_op.observation_generation != captured_generation
      Rails.logger.info("[RefundReconciliationService] Observation generation advanced (#{captured_generation} -> #{refund_op.observation_generation}) for op ##{refund_op.id}. Discarding stale GET response.")
      clear_lease!(refund_op)
      return :stale_observation_discarded
    end

    # If gateway has no record and request was recent (< 5 min), retain reservation and backoff
    return if gateway_status.present?

    if refund_op.created_at >= 10.minutes.ago
      release_claim!(refund_op, claim_token, retry_delay: 5.minutes)
      :pending_at_gateway
    else
      # Unresolved for > 10 min: mark reconciliation_needed, retain reservation
      refund_op.assign_attributes(
        observation_generation: refund_op.observation_generation + 1,
        last_gateway_observed_at: Time.current,
        claim_token: nil,
        claim_expires_at: nil,
        next_reconciliation_at: 15.minutes.from_now
      )
      refund_op.require_reconciliation!
      alert_staff(refund_op)
      :reconciliation_needed
    end
  end
  # rubocop:enable Metrics/MethodLength

  # Map gateway status
  # rubocop:todo Metrics/AbcSize, Metrics/MethodLength
  def self.apply_gateway_status!(refund_op, gateway_resp, gateway_status)
    case gateway_status
    when "processed"
      refund_op.observation_generation += 1
      refund_op.last_gateway_status = "processed"
      refund_op.last_gateway_observed_at = Time.current
      clear_lease!(refund_op)

      RefundService.apply_refund_success!(
        refund_op: refund_op,
        gateway_refund_id: gateway_resp["id"] || refund_op.gateway_refund_id,
        gateway_response: gateway_resp,
        reason: refund_op.reason
      )
      :processed
    when "failed"
      refund_op.observation_generation += 1
      refund_op.last_gateway_status = "failed"
      refund_op.last_gateway_observed_at = Time.current
      clear_lease!(refund_op)

      err_msg = gateway_resp.dig("error", "description") || "Gateway marked refund failed"
      refund_op.mark_failed!(err_msg, gateway_resp)
      alert_staff(refund_op)
      :failed
    when "pending", "created", "queued"
      refund_op.assign_attributes(
        last_gateway_status: gateway_status,
        last_gateway_observed_at: Time.current,
        observation_generation: refund_op.observation_generation + 1,
        claim_token: nil,
        claim_expires_at: nil,
        next_reconciliation_at: 5.minutes.from_now
      )
      refund_op.submit!
      :retained_submitted
    else
      # Unknown provider status: quarantine into reconciliation_needed
      refund_op.assign_attributes(
        last_gateway_status: gateway_status,
        last_gateway_observed_at: Time.current,
        observation_generation: refund_op.observation_generation + 1,
        requires_manual_review: true,
        manual_review_reason: "Unknown provider status: #{gateway_status}",
        claim_token: nil,
        claim_expires_at: nil,
        next_reconciliation_at: 30.minutes.from_now
      )
      refund_op.require_reconciliation!
      :unknown_quarantined
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/MethodLength

  def self.gateway_refund_id_collision?(error)
    error.is_a?(ActiveRecord::RecordNotUnique) ||
      (error.is_a?(ActiveRecord::RecordInvalid) && error.record&.errors&.of_kind?(:gateway_refund_id, :taken))
  end

  # rubocop:todo Metrics/MethodLength
  def self.quarantine_collision!(refund_op, payment:, order:, gateway_resp:, error:)
    gw_id = gateway_resp&.dig("id") || refund_op.gateway_refund_id
    existing_owner = RefundOperation.find_by(gateway_refund_id: gw_id)

    # 1. Post-rollback boundary: persist anomaly on clean connection
    ReconciliationAnomalyRecorder.record!(
      gateway_refund_id: gw_id,
      existing_op_id: existing_owner&.id,
      existing_pay_id: existing_owner&.payment_id,
      conflicting_op_id: refund_op.id,
      conflicting_pay_id: payment.id,
      anomaly_type: "unique_gateway_refund_id_collision",
      reason: "Gateway refund ID #{gw_id} during reconciliation is already claimed by RefundOperation ##{existing_owner&.id}",
      details: { "error" => error.message, "timestamp" => Time.current.iso8601 }
    )

    # 2. Fresh transaction: quarantine conflicting refund_op to reconciliation_needed requiring manual review
    refund_op.reload
    order.with_lock do
      payment.with_lock do
        refund_op.with_lock do
          refund_op.reload
          refund_op.assign_attributes(
            requires_manual_review: true,
            manual_review_reason: "Duplicate gateway refund ID collision with operation ##{existing_owner&.id}",
            claim_token: nil,
            claim_expires_at: nil,
            next_reconciliation_at: 1.hour.from_now
          )
          refund_op.require_reconciliation!
        end
      end
    end
    :collision_quarantined
  end
  # rubocop:enable Metrics/MethodLength
  private_class_method :hold_back_outcome, :apply_gateway_status!, :gateway_refund_id_collision?, :quarantine_collision!

  def self.clear_lease!(refund_op)
    refund_op.update_columns(claim_token: nil, claim_expires_at: nil)
  end

  def self.release_claim!(refund_op, claim_token, retry_delay: 5.minutes)
    RefundOperation.where(id: refund_op.id, claim_token: claim_token).update_all(
      claim_token: nil,
      claim_expires_at: nil,
      next_reconciliation_at: Time.current + retry_delay
    )
  end
end
# rubocop:enable Rails/SkipsModelValidations
