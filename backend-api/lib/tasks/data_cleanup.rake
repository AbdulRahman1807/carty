# frozen_string_literal: true

namespace :data do
  desc "Backfill anonymization for historical deleted user accounts, order snapshots, payments, and notifications. Set DRY_RUN=false to apply changes."
  task backfill_anonymize_deleted_user_pii: :environment do
    dry_run = ENV["DRY_RUN"] != "false"
    target_user_id = ENV["USER_ID"].presence
    target_order_number = ENV["ORDER_NUMBER"].presence
    target_store_slug = ENV["STORE_SLUG"].presence

    logger = Logger.new($stdout)
    logger.formatter = proc do |severity, datetime, _progname, msg|
      "#{datetime.strftime('%Y-%m-%d %H:%M:%S')} [#{severity}] #{msg}\n"
    end

    logger.info("=== Starting Historical Deleted Customer PII Backfill ===")
    logger.info("Mode: #{dry_run ? 'DRY-RUN (Simulating changes, no database mutations)' : 'LIVE EXECUTION (Mutating records)'}")

    # Production safety guard
    if Rails.env.production? && !dry_run && ENV["CONFIRM_PRODUCTION_BACKFILL"] != "true"
      logger.error("[ABORTED] Live backfill cannot run in production without CONFIRM_PRODUCTION_BACKFILL=true.")
      next
    end

    stats = {
      users_examined: 0,
      ambiguous_users_flagged: 0,
      orders_anonymized: 0,
      payments_anonymized: 0,
      refund_ops_anonymized: 0,
      notifications_anonymized: 0,
      returns_anonymized: 0,
      errors: 0,
    }

    # Resolve store filter if provided
    org = nil
    if target_store_slug.present?
      org = Organization.find_by(slug: target_store_slug)
      if org.nil?
        logger.error("Store with slug '#{target_store_slug}' not found.")
        next
      end
      logger.info("Scoped to Store: #{org.name} (ID: #{org.id})")
    end

    # -------------------------------------------------------------------------
    # CASE 1: TARGETED SINGLE-ORDER CLEANUP (e.g., Guest DPDP Erasure Request)
    # -------------------------------------------------------------------------
    if target_order_number.present?
      order = Order.find_by(order_number: target_order_number)
      if order.nil?
        logger.error("Order with number #{target_order_number} not found.")
        next
      end

      if org.present? && order.org_id != org.id
        logger.error("Order ##{target_order_number} does not belong to store '#{target_store_slug}' (Order Org ID: #{order.org_id}, Expected Org ID: #{org.id}).")
        next
      end

      if target_user_id.present? && order.user_id != target_user_id.to_i
        logger.error("Order ##{target_order_number} does not belong to user ID #{target_user_id}.")
        next
      end

      logger.info("Targeting single order: #{order.order_number} (ID: #{order.id})")

      # Inspect scope of modifications
      needs_snapshot = (order.shipping_address.present? && order.shipping_address.exclude?("[REDACTED]")) ||
                       (order.billing_address.present? && order.billing_address.exclude?("[REDACTED]"))
      needs_canc = order.cancelled? && order.cancellation_reason.present? && order.cancellation_reason != "Cancelled by customer"
      payments_count = order.payments.count
      refund_ops_count = order.payments.flat_map(&:refund_operations).size
      notif_count = NotificationDelivery.where(record_type: "Order", record_id: order.id).where.not(recipient: "anonymized@deleted.local").count
      returns_count = order.order_returns.where.not(admin_notes: "[REDACTED]").count

      if needs_snapshot || needs_canc
        stats[:orders_anonymized] += 1
      end
      stats[:payments_anonymized] += payments_count
      stats[:refund_ops_anonymized] += refund_ops_count
      stats[:notifications_anonymized] += notif_count
      stats[:returns_anonymized] += returns_count

      if dry_run
        logger.info("  [Dry-Run] Would anonymize address snapshots, cancellation reason, #{payments_count} payments, #{refund_ops_count} refunds, #{notif_count} notifications, and #{returns_count} returns for Order ##{order.order_number}")
      else
        ActiveRecord::Base.transaction do
          order.anonymize_customer_pii!
        end
        logger.info("  [Applied] Successfully anonymized Order ##{order.order_number}")
      end

      logger.info("=== Backfill Complete ===")
      logger.info("Summary of Findings & Actions: #{stats.inspect}")
      next
    end

    # -------------------------------------------------------------------------
    # CASE 2: COMPREHENSIVE HISTORICAL CLEANUP & AMBIGUITY REPORTING
    #
    # Scope Definition:
    # 1. Confirmed deleted accounts: deleted_at IS NOT NULL (strictly corroborated).
    # 2. Ambiguous accounts: deleted_at IS NULL but email/name matches placeholder pattern.
    #    CRITICAL RULE: Do NOT automatically delete or alter active accounts. Report for manual audit.
    # -------------------------------------------------------------------------

    # A. Audit and flag ambiguous accounts without mutating them
    ambiguous_query = User.where(deleted_at: nil).where(
      "email_address LIKE 'deleted-user-%' OR " \
      "email_address LIKE '%@anonymized.local' OR " \
      "name = 'Deleted User' OR " \
      "name LIKE 'Deleted User%'"
    )
    ambiguous_query = ambiguous_query.where(id: target_user_id) if target_user_id.present?
    ambiguous_query = ambiguous_query.where(org_id: org.id) if org.present?

    ambiguous_count = ambiguous_query.count
    if ambiguous_count > 0
      logger.warn("Found #{ambiguous_count} ambiguous account(s) matching placeholder patterns with deleted_at=nil.")
      ambiguous_query.find_each do |amb_user|
        stats[:ambiguous_users_flagged] += 1
        logger.warn("  [Ambiguous Account] User ##{amb_user.id} matches placeholder pattern but has deleted_at=nil. Flagged for manual audit (NOT mutated).")
      end
    end

    # B. Confirmed deleted accounts (deleted_at is explicitly set)
    base_user_query = User.where.not(deleted_at: nil)
    base_user_query = base_user_query.where(id: target_user_id) if target_user_id.present?
    base_user_query = base_user_query.where(org_id: org.id) if org.present?

    total_confirmed_users = base_user_query.count
    logger.info("Identified #{total_confirmed_users} confirmed deleted account(s) with explicit deleted_at timestamp.")

    base_user_query.find_each do |user|
      stats[:users_examined] += 1

      ActiveRecord::Base.transaction do
        # Process user orders
        user.orders.find_each do |order|
          needs_snapshot_scrub = false
          if order.shipping_address.present? && order.shipping_address.exclude?("[REDACTED]")
            needs_snapshot_scrub = true
          end
          if order.billing_address.present? && order.billing_address.exclude?("[REDACTED]")
            needs_snapshot_scrub = true
          end
          if order.cancelled? && order.cancellation_reason.present? && order.cancellation_reason != "Cancelled by customer"
            needs_snapshot_scrub = true
          end

          if needs_snapshot_scrub
            stats[:orders_anonymized] += 1
            if dry_run
              logger.info("  [Dry-Run] Would anonymize snapshots for Order ##{order.order_number} (ID: #{order.id})")
            else
              order.anonymize_customer_pii!
              logger.info("  [Applied] Anonymized snapshots for Order ##{order.order_number} (ID: #{order.id})")
            end
          end

          # Payments for this order
          order.payments.find_each do |payment|
            needs_payment_scrub = false
            if payment.gateway_response.is_a?(Hash) && payment.gateway_response.present?
              gw_keys = %w[email contact phone customer_name customer_email customer_phone cardholder_name vpa]
              if gw_keys.any? { |k| payment.gateway_response[k].present? && payment.gateway_response[k] != "[REDACTED]" }
                needs_payment_scrub = true
              end
            end

            if needs_payment_scrub
              stats[:payments_anonymized] += 1
              if dry_run
                logger.info("    [Dry-Run] Would scrub payment gateway_response for Payment ##{payment.id}")
              else
                payment.anonymize_customer_pii!
                logger.info("    [Applied] Scrubbed payment gateway_response for Payment ##{payment.id}")
              end
            end

            # Refund operations
            payment.refund_operations.find_each do |ro|
              if ro.gateway_response.is_a?(Hash) && ro.gateway_response.present?
                stats[:refund_ops_anonymized] += 1
                if dry_run
                  logger.info("    [Dry-Run] Would scrub refund gateway_response for RefundOperation ##{ro.id}")
                else
                  scrubbed_ro = ro.gateway_response.deep_dup
                  payment.scrub_pii_hash!(scrubbed_ro)
                  ro.update_columns(gateway_response: scrubbed_ro) # rubocop:disable Rails/SkipsModelValidations -- one-off data repair
                end
              end
            end
          end

          # Notification deliveries for this order
          order_deliveries = NotificationDelivery.where(record_type: "Order", record_id: order.id)
                                                .where.not(recipient: "anonymized@deleted.local")
          notif_count = order_deliveries.count
          if notif_count > 0
            stats[:notifications_anonymized] += notif_count
            if dry_run
              logger.info("    [Dry-Run] Would anonymize #{notif_count} order notification deliveries for Order ##{order.id}")
            else
              order_deliveries.update_all(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- one-off data repair
              logger.info("    [Applied] Anonymized #{notif_count} order notification deliveries for Order ##{order.id}")
            end
          end
        end

        # Notification deliveries for the user record itself
        user_deliveries = NotificationDelivery.where(record_type: "User", record_id: user.id)
                                              .where.not(recipient: "anonymized@deleted.local")
        u_notif_count = user_deliveries.count
        if u_notif_count > 0
          stats[:notifications_anonymized] += u_notif_count
          if dry_run
            logger.info("  [Dry-Run] Would anonymize #{u_notif_count} user notification deliveries for User ##{user.id}")
          else
            user_deliveries.update_all(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- one-off data repair
          end
        end

        # Order returns authored by this user
        user_returns = OrderReturn.where(user_id: user.id).where.not(admin_notes: "[REDACTED]")
        if user_returns.exists?
          stats[:returns_anonymized] += user_returns.count
          if dry_run
            logger.info("  [Dry-Run] Would anonymize #{user_returns.count} order returns for User ##{user.id}")
          else
            user_returns.update_all(reason: "Return requested by customer", admin_notes: "[REDACTED]") # rubocop:disable Rails/SkipsModelValidations -- one-off data repair
          end
        end

        raise ActiveRecord::Rollback if dry_run
      end
    rescue StandardError => e
      stats[:errors] += 1
      logger.error("Error processing User ##{user.id}: #{e.message}")
    end

    logger.info("=== Backfill Complete ===")
    logger.info("Summary of Findings & Actions: #{stats.inspect}")
    if dry_run
      logger.info("Notice: DRY-RUN was active. No database mutations occurred. Run with DRY_RUN=false to apply.")
    end
  end
end
