# app/services/order_fulfillment_service.rb
# frozen_string_literal: true

class OrderFulfillmentService
  class FulfillmentError < StandardError
    attr_reader :status_code

    def initialize(message, status_code = :unprocessable_entity)
      super(message)
      @status_code = status_code
    end
  end

  # Transitions order from confirmed to processing
  def self.mark_processing!(order, actor:, notes: nil)
    authorize_admin_actor!(order, actor)

    order.with_lock do
      if order.status == "processing"
        return order # Idempotent no-op
      end

      unless order.may_start_processing?
        raise FulfillmentError.new(
          "Order cannot transition to processing from status '#{order.status}'. Must be #{Order.allowed_statuses_sentence(:start_processing)}.",
          :unprocessable_entity
        )
      end

      order.start_processing!(actor: actor, notes: notes)
      order
    end
  end

  # Records carrier/tracking information and marks order as shipped. For a courier in the
  # store's list (Courier), the tracking link is built from the tracking number unless one is
  # given; the courier's name is saved as the list spells it.
  def self.ship!(order, carrier_name:, tracking_number:, tracking_url: nil, actor:, notes: nil)
    authorize_admin_actor!(order, actor)
    validate_tracking_data!(carrier_name, tracking_number, tracking_url)

    order.with_lock do
      # Idempotency check: if already shipped with identical carrier & tracking
      if order.status == "shipped" &&
         order.carrier_name == (Courier.named(carrier_name)&.name || carrier_name.to_s.strip) &&
         order.tracking_number == tracking_number.to_s.strip
        return order
      end

      unless order.may_ship?
        raise FulfillmentError.new(
          "Order cannot be marked as shipped from status '#{order.status}'. Must be #{Order.allowed_statuses_sentence(:ship)}.",
          :unprocessable_entity
        )
      end

      courier = Courier.named(carrier_name)
      cleaned_carrier = courier&.name || carrier_name.to_s.strip
      cleaned_tracking = tracking_number.to_s.strip
      cleaned_url = tracking_url.presence&.strip || courier&.link_for(cleaned_tracking)

      # Saved with the status change (the ship event sets shipped_at).
      order.assign_attributes(carrier_name: cleaned_carrier, tracking_number: cleaned_tracking, tracking_url: cleaned_url)
      order.ship!(
        actor: actor,
        notes: notes,
        metadata: { "carrier_name" => cleaned_carrier, "tracking_number" => cleaned_tracking, "tracking_url" => cleaned_url }
      )
      Notifications.deliver_later("order_shipped", order)

      order
    end
  end

  # Marks a shipped order as delivered. For cash on delivery, the courier has collected the
  # total: it is recorded as the order's cash payment in the same save.
  def self.deliver!(order, actor:, notes: nil)
    authorize_admin_actor!(order, actor)

    order.with_lock do
      if order.status == "delivered"
        return order # Idempotent no-op
      end

      unless order.may_deliver?
        raise FulfillmentError.new(
          "Order cannot be marked as delivered from status '#{order.status}'. Must be #{Order.allowed_statuses_sentence(:deliver)}.",
          :unprocessable_entity
        )
      end

      CashOnDelivery.record_collection!(order, actor: actor)
      order.deliver!(actor: actor, notes: notes)
      Notifications.deliver_later("order_delivered", order)

      order
    end
  end

  # The courier couldn't deliver (the customer refused it, couldn't be reached, or the address
  # was wrong) and brought the parcel back: "return to origin" (RTO). The order is cancelled and
  # its items go back into stock unless restock is false (a damaged parcel). Its coupon use is
  # released. A prepaid order is refunded in full (CancellationRefundJob, queued in this
  # transaction like a cancellation's); a cash-on-delivery order was never paid, so its tax
  # invoice, issued at shipment, is reversed by a credit note instead.
  def self.return_to_origin!(order, actor:, reason: nil, restock: true)
    authorize_admin_actor!(order, actor)
    note = reason.to_s.strip
    raise FulfillmentError.new("Reason is too long (maximum 500 characters)", :unprocessable_entity) if note.length > 500

    order.with_lock do
      return order if order.cancelled? && order.order_fulfillment_events.exists?(event_type: "returned_to_origin")

      unless order.may_return_to_origin?
        raise FulfillmentError.new(
          "Only a shipped order can be marked as returned by the courier (current status: '#{order.status}')",
          :unprocessable_entity
        )
      end

      if restock
        order.release_inventory!
      else
        order.release_coupon_redemption!
        order.update_columns(inventory_released: true) # rubocop:disable Rails/SkipsModelValidations
      end

      order.cancellation_reason = ["Returned by the courier", note.presence].compact.join(": ")
      order.return_to_origin!(
        actor: actor,
        notes: note.presence,
        metadata: { "restocked" => restock, "carrier_name" => order.carrier_name, "tracking_number" => order.tracking_number }.compact
      )

      payment = OrderCancellationService.refundable_payment(order)
      refund_amount = payment&.remaining_refundable_amount || BigDecimal("0")
      if refund_amount.positive?
        CancellationRefundJob.perform_later(order.id, actor.is_a?(User) ? actor.id : nil)
      elsif order.cash_on_delivery?
        CreditNoteIssuer.issue_for_undelivered!(order)
      end

      if actor.is_a?(User)
        ActivityEvent.record!(
          action: "order.returned_to_origin",
          actor: actor,
          subject: order,
          store: order.organization,
          changes: { "status" => { "from" => "shipped", "to" => "cancelled" } },
          metadata: { reason: note.presence, restocked: restock, refund_amount: (ActivityEvent.money(refund_amount) if refund_amount.positive?) }.compact
        )
      end
      Notifications.deliver_later("order_cancelled", order, cancelled_by: "store", refund_amount: refund_amount.to_s("F"), undelivered: true)

      order
    end
  end

  private_class_method def self.authorize_admin_actor!(order, actor)
    return if actor == :system

    unless actor.is_a?(User) && actor.store_team? && actor.org_id == order.org_id
      raise FulfillmentError.new("Actor is not authorized to fulfill orders for this store", :forbidden)
    end
  end

  private_class_method def self.validate_tracking_data!(carrier_name, tracking_number, tracking_url)
    carrier = carrier_name.to_s.strip
    tracking = tracking_number.to_s.strip

    if carrier.blank?
      raise FulfillmentError.new("Carrier name is required to record shipment", :unprocessable_entity)
    end

    if carrier.length > 100
      raise FulfillmentError.new("Carrier name is too long (maximum 100 characters)", :unprocessable_entity)
    end

    if tracking.blank?
      raise FulfillmentError.new("Tracking number is required to record shipment", :unprocessable_entity)
    end

    if tracking.length < 4 || tracking.length > 100
      raise FulfillmentError.new("Tracking number must be between 4 and 100 characters", :unprocessable_entity)
    end

    if tracking_url.present?
      url = tracking_url.to_s.strip
      uri = URI.parse(url) rescue nil
      unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
        raise FulfillmentError.new("Tracking URL must be a valid HTTP or HTTPS URL", :unprocessable_entity)
      end
    end
  end
end
