# app/services/order_return_service.rb
# frozen_string_literal: true

class OrderReturnService
  # Returns whose units can't be returned again.
  ACTIVE_RETURN_STATUSES = %w[requested approved completed].freeze

  class ReturnError < StandardError
    attr_reader :status_code

    def initialize(message, status_code = :unprocessable_entity)
      super(message)
      @status_code = status_code
    end
  end

  # Customer submits a return request for eligible delivered order and items
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.request_return!(order:, user:, reason:, items_payload: nil, notes: nil)
    raise ReturnError.new("Return reason is required", :unprocessable_entity) if reason.blank?

    order.with_lock do
      unless order.user_id == user.id
        raise ReturnError.new("Not authorized to request return for this order", :forbidden)
      end

      unless order.status == "delivered"
        raise ReturnError.new(
          "Only delivered orders are eligible for return (current status: '#{order.status}')",
          :unprocessable_entity
        )
      end

      delivery_time = order.delivered_at || order.updated_at
      window = order.return_window
      if delivery_time < window.ago
        days = window.in_days.to_i
        raise ReturnError.new(
          "Return window has expired (#{days} days from delivery)",
          :unprocessable_entity
        )
      end

      # Determine and validate return items
      items_to_process = []
      if items_payload.blank?
        # Full order return request
        order.order_items.each do |item|
          active_qty = active_return_quantity_for(item)
          available_qty = item.quantity - active_qty
          if available_qty > 0
            items_to_process << { order_item: item, quantity: available_qty, reason: reason }
          end
        end

        if items_to_process.blank?
          raise ReturnError.new("All items in this order already have active or completed return requests", :unprocessable_entity)
        end
      else
        requested_item_ids = Set.new
        Array(items_payload).each do |raw_item|
          unless raw_item.respond_to?(:key?)
            raise ReturnError.new("Each returned item needs an order_item_id and a quantity", :unprocessable_entity)
          end

          item_id = raw_item[:order_item_id] || raw_item["order_item_id"]
          qty = (raw_item[:quantity] || raw_item["quantity"]).to_i
          item_reason = raw_item[:reason].presence || raw_item["reason"].presence || reason

          order_item = order.order_items.find_by(id: item_id)
          unless order_item
            raise ReturnError.new("Item ##{item_id} does not belong to this order", :unprocessable_entity)
          end

          # The quantity limit is per line, so a line listed twice would get past it.
          unless requested_item_ids.add?(order_item.id)
            raise ReturnError.new("'#{order_item.product_name}' is listed more than once", :unprocessable_entity)
          end

          if qty < 1
            raise ReturnError.new("Quantity for '#{order_item.product_name}' must be at least 1", :unprocessable_entity)
          end

          active_qty = active_return_quantity_for(order_item)
          available_qty = order_item.quantity - active_qty

          if available_qty <= 0
            raise ReturnError.new("Item '#{order_item.product_name}' already has an active or completed return request", :unprocessable_entity)
          end

          if qty > available_qty
            raise ReturnError.new(
              "Cannot return #{qty} units of '#{order_item.product_name}'. Only #{available_qty} units available for return.",
              :unprocessable_entity
            )
          end

          items_to_process << { order_item: order_item, quantity: qty, reason: item_reason }
        end
      end

      # What the returned units cost the customer after the coupon, with any GST charged on top
      # (ReturnValuation); shipping goes back with the last units.
      estimated_refund = ReturnValuation.new(order).value(
        items_to_process.map { |it| [it[:order_item], it[:quantity]] }, returned_units(order)
      ).amount

      order_return = order.order_returns.create!(
        org_id: order.org_id,
        user: user,
        status: "requested",
        reason: reason,
        customer_note: notes.presence,
        refund_amount: estimated_refund,
        requested_at: Time.current
      )

      items_to_process.each do |it|
        order_return.order_return_items.create!(
          order_item: it[:order_item],
          quantity: it[:quantity],
          reason: it[:reason]
        )
      end

      order.request_return!(
        actor: user,
        notes: reason,
        metadata: { "return_id" => order_return.id, "refund_amount" => estimated_refund.to_s, "items_count" => items_to_process.size }
      )
      Notifications.deliver_later("return_requested", order_return)
      Notifications.deliver_later("staff_return_requested", order_return)

      order_return
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Admin approves a customer's return request.
  # Critical Invariant: DOES NOT assume goods are received. DOES NOT restore inventory or issue refund!
  # rubocop:todo Metrics/MethodLength
  def self.approve!(order_return:, admin:, notes: nil)
    authorize_store_team!(order_return, admin)

    order = order_return.order
    order.with_lock do
      order_return.with_lock do
        if order_return.status == "approved"
          return order_return # Idempotent no-op
        end

        unless order_return.may_approve?
          raise ReturnError.new("Cannot approve return in status '#{order_return.status}'", :unprocessable_entity)
        end

        order_return.assign_attributes(
          actioned_at: Time.current,
          actioned_by: admin,
          admin_notes: notes.presence || order_return.admin_notes
        )
        order_return.approve!

        order.approve_return!(
          actor: admin,
          notes: notes,
          metadata: { "return_id" => order_return.id, "approved_at" => order_return.actioned_at.iso8601 }
        )
        Notifications.deliver_later("return_approved", order_return)

        order_return
      end
    end
  end
  # rubocop:enable Metrics/MethodLength

  # Admin rejects a customer's return request.
  # rubocop:todo Metrics/MethodLength
  def self.reject!(order_return:, admin:, reason: nil)
    authorize_store_team!(order_return, admin)

    order = order_return.order
    order.with_lock do
      order_return.with_lock do
        if order_return.status == "rejected"
          return order_return # Idempotent no-op
        end

        unless order_return.may_reject?
          raise ReturnError.new("Cannot reject return in status '#{order_return.status}'", :unprocessable_entity)
        end

        order_return.assign_attributes(
          actioned_at: Time.current,
          actioned_by: admin,
          admin_notes: reason.presence || order_return.admin_notes
        )
        order_return.reject!

        # The order goes back to delivered.
        order.reject_return!(actor: admin, notes: reason, metadata: { "return_id" => order_return.id, "rejection_reason" => reason })
        Notifications.deliver_later("return_rejected", order_return, reason: reason.presence)

        order_return
      end
    end
  end
  # rubocop:enable Metrics/MethodLength

  # The store team physically receives returned goods at the warehouse and restocks inventory. The refund is
  # queued as ReturnRefundJob in the same transaction (Solid Queue uses the primary database), so
  # it commits with the receipt and the Razorpay call never runs under this order's row lock.
  #
  # An order paid in cash on delivery can't be refunded through Razorpay: the team refunds the
  # customer itself (UPI, bank transfer or cash) and says how here, with the transfer's
  # reference, and the job records that refund (RefundService.record_manual_refund).
  # rubocop:todo Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
  def self.receive_and_complete!(order_return:, admin:, restock: true, refund_amount: nil, notes: nil, refund_method: nil, refund_reference: nil)
    authorize_store_team!(order_return, admin)

    order = order_return.order
    order.with_lock do
      order_return.with_lock do
        if order_return.status == "completed"
          return { order_return: order_return, already_completed: true }
        end

        unless order_return.may_complete?
          raise ReturnError.new(
            "Return must be approved before receiving items (current status: '#{order_return.status}')",
            :unprocessable_entity
          )
        end

        calculated_refund = order_return.refund_amount
        final_refund = refund_amount.present? ? parse_refund_amount(refund_amount) : calculated_refund
        # Staff can refund the returned items' value or less; refunding more is a refund by hand.
        if calculated_refund.present? && final_refund > calculated_refund && !admin.owner?
          raise ReturnError.new(
            "Only the store owner can refund more than the returned items' value (₹#{ActivityEvent.money(calculated_refund)})",
            :forbidden
          )
        end

        payment = refundable_payment(order)
        check_refund_fits_payment!(payment, final_refund)
        if payment&.cash? && final_refund.positive? && RefundOperation::MANUAL_REFUND_METHODS.exclude?(refund_method.to_s)
          raise ReturnError.new(
            "This order was paid in cash on delivery. Refund the customer by UPI, bank transfer or cash, then say how you refunded them.",
            :unprocessable_entity
          )
        end

        # The refund is recorded after this commits (ReturnRefundJob), so a reference that can't
        # be saved there would fail unseen, after the stock was restocked.
        if refund_reference.to_s.strip.length > RefundOperation::EXTERNAL_REFERENCE_MAX_LENGTH
          raise ReturnError.new("The refund reference can be at most #{RefundOperation::EXTERNAL_REFERENCE_MAX_LENGTH} characters", :unprocessable_entity)
        end

        # Only once the refund is accepted: a refused receipt must leave stock as it was.
        if restock
          ProductVariant.restock!(order_return.order_return_items.joins(:order_item).group("order_items.product_variant_id").sum(:quantity))
        end

        order_return.assign_attributes(
          received_at: Time.current,
          received_by: admin,
          refund_amount: final_refund,
          admin_notes: notes.presence || order_return.admin_notes
        )
        order_return.complete!

        # "returned" once every item has come back (Order#all_items_returned?), else "delivered".
        order.complete_return!(
          actor: admin,
          notes: notes,
          metadata: { "return_id" => order_return.id, "restocked" => restock, "refund_amount" => final_refund.to_s }
        )
        ActivityEvent.record!(
          action: "return.completed",
          actor: admin,
          subject: order_return,
          store: order.organization,
          changes: { "status" => { "from" => "approved", "to" => "completed" } },
          metadata: {
            order_number: order.order_number,
            refund_amount: ActivityEvent.money(final_refund),
            calculated_refund_amount: (ActivityEvent.money(calculated_refund) if calculated_refund.present? && calculated_refund != final_refund),
            restocked: restock,
          }.compact
        )
        if final_refund.positive? && payment
          refund_args = [order_return.id, admin.id]
          refund_args += [refund_method.to_s, refund_reference.to_s.strip.presence] if payment.cash?
          ReturnRefundJob.perform_later(*refund_args)
        end
        Notifications.deliver_later("return_received", order_return)

        {
          order_return: order_return,
          already_completed: false,
          refund_amount: final_refund,
        }
      end
    end
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength

  # Refunds a received return's agreed amount. Runs in ReturnRefundJob, outside any order lock.
  # Safe to run more than once: it does nothing once this return's refund has been started.
  # refund_method / reference: how the team refunded a cash-on-delivery payment itself.
  # rubocop:todo Metrics/MethodLength
  def self.issue_refund!(order_return, actor: nil, refund_method: nil, reference: nil)
    return nil unless order_return&.status == "completed"

    amount = order_return.refund_amount.to_d
    payment = refundable_payment(order_return.order)
    return nil unless amount.positive? && payment

    key = refund_idempotency_key(order_return, payment)
    return nil if payment.refund_operations.exists?(idempotency_key: key)

    if payment.cash?
      return RefundService.record_manual_refund(
        payment: payment, amount: amount, refund_method: refund_method, reference: reference,
        reason: "Return refund for return ##{order_return.id}: #{order_return.reason}", actor: actor, idempotency_key: key,
        order_return: order_return
      )
    end

    RefundService.process_refund(
      payment: payment,
      amount: amount,
      reason: "Return refund for return ##{order_return.id}: #{order_return.reason}",
      actor: actor,
      idempotency_key: key,
      order_return: order_return
    )
  end
  # rubocop:enable Metrics/MethodLength

  # The order's own payment; a duplicate payment is refunded through its own flow.
  def self.refundable_payment(order)
    order.payments.where(duplicate_of_payment_id: nil, status: %w[completed partially_refunded])
         .order(:created_at).last
  end


  # Idempotency key of the refund a received return issues (also used to find it).
  def self.refund_idempotency_key(order_return, payment)
    "return_rfnd_#{order_return.id}_#{payment.id}"
  end

  # Units of each of the order's items still free to return (not in a pending or finished
  # return), as { order_item_id => units }. Uses the order's returns and their items when they
  # are already loaded (the order list preloads them), so a page of orders runs no query per
  # order; otherwise one query.
  def self.returnable_quantities(order)
    returns = order.association(:order_returns)
    in_returns =
      if returns.loaded? && returns.target.all? { |order_return| order_return.association(:order_return_items).loaded? }
        returns.target.select { |order_return| ACTIVE_RETURN_STATUSES.include?(order_return.status) }
               .flat_map(&:order_return_items)
               .each_with_object(Hash.new(0)) { |item, units| units[item.order_item_id] += item.quantity }
      else
        returned_units(order)
      end
    order.order_items.to_h { |item| [item.id, item.quantity - in_returns.fetch(item.id, 0)] }
  end

  # Units of each of the order's items in returns that count (ACTIVE_RETURN_STATUSES), as
  # { order_item_id => units }; with `before`, only returns made before that one.
  def self.returned_units(order, before: nil)
    scope = OrderReturnItem.joins(:order_return)
                           .where(order_returns: { order_id: order.id, status: ACTIVE_RETURN_STATUSES })
    scope = scope.where(order_returns: { id: ...before.id }) if before
    scope.group(:order_item_id).sum(:quantity)
  end

  # What a return's units are worth, valued as when it was requested (ReturnValuation).
  def self.valuation(order_return)
    ReturnValuation.new(order_return.order).value(
      order_return.order_return_items.includes(:order_item).map { |ri| [ri.order_item, ri.quantity] },
      returned_units(order_return.order, before: order_return)
    )
  end

  private_class_method def self.parse_refund_amount(value)
    amount = BigDecimal(value.to_s, exception: false)
    unless amount&.finite? && !amount.negative?
      raise ReturnError.new("Refund amount must be a number, zero or more", :unprocessable_entity)
    end

    amount.round(2, BigDecimal::ROUND_HALF_UP)
  end

  private_class_method def self.check_refund_fits_payment!(payment, amount)
    return unless payment && amount.present? && amount > payment.remaining_refundable_amount

    raise ReturnError.new(
      "Only ₹#{ActivityEvent.money(payment.remaining_refundable_amount)} of this payment is left to refund",
      :unprocessable_entity
    )
  end

  private_class_method def self.active_return_quantity_for(order_item)
    OrderReturnItem.joins(:order_return)
                   .where(order_item_id: order_item.id)
                   .where(order_returns: { status: ACTIVE_RETURN_STATUSES })
                   .sum(:quantity)
  end

  private_class_method def self.authorize_store_team!(order_return, admin)
    unless admin&.store_team? && order_return.org_id == admin.org_id
      raise ReturnError.new("Store team access required for this store", :forbidden)
    end
  end
end
