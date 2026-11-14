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

      unless order.status == "confirmed"
        raise FulfillmentError.new(
          "Order cannot transition to processing from status '#{order.status}'. Must be 'confirmed'.",
          :unprocessable_entity
        )
      end

      from = order.status
      order.update!(status: "processing")

      order.record_fulfillment_event!(
        event_type: "processing",
        from_status: from,
        to_status: "processing",
        actor: actor,
        notes: notes,
        metadata: { "transition" => "#{from} -> processing" }
      )

      order
    end
  end

  # Records carrier/tracking information and marks order as shipped
  def self.ship!(order, carrier_name:, tracking_number:, tracking_url: nil, actor:, notes: nil)
    authorize_admin_actor!(order, actor)
    validate_tracking_data!(carrier_name, tracking_number, tracking_url)

    order.with_lock do
      # Idempotency check: if already shipped with identical carrier & tracking
      if order.status == "shipped" &&
         order.carrier_name == carrier_name.to_s.strip &&
         order.tracking_number == tracking_number.to_s.strip
        return order
      end

      unless %w[confirmed processing].include?(order.status)
        raise FulfillmentError.new(
          "Order cannot be marked as shipped from status '#{order.status}'. Must be 'confirmed' or 'processing'.",
          :unprocessable_entity
        )
      end

      from = order.status
      cleaned_carrier = carrier_name.to_s.strip
      cleaned_tracking = tracking_number.to_s.strip
      cleaned_url = tracking_url.presence&.strip

      order.update!(
        status: "shipped",
        carrier_name: cleaned_carrier,
        tracking_number: cleaned_tracking,
        tracking_url: cleaned_url,
        shipped_at: Time.current
      )

      order.record_fulfillment_event!(
        event_type: "shipped",
        from_status: from,
        to_status: "shipped",
        actor: actor,
        notes: notes,
        metadata: {
          "carrier_name" => cleaned_carrier,
          "tracking_number" => cleaned_tracking,
          "tracking_url" => cleaned_url,
          "shipped_at" => order.shipped_at.iso8601
        }
      )
      Notifications.deliver_later("order_shipped", order)

      order
    end
  end

  # Marks a shipped order as delivered
  def self.deliver!(order, actor:, notes: nil)
    authorize_admin_actor!(order, actor)

    order.with_lock do
      if order.status == "delivered"
        return order # Idempotent no-op
      end

      unless order.status == "shipped"
        raise FulfillmentError.new(
          "Order cannot be marked as delivered from status '#{order.status}'. Must be 'shipped'.",
          :unprocessable_entity
        )
      end

      from = order.status
      order.update!(
        status: "delivered",
        delivered_at: Time.current
      )

      order.record_fulfillment_event!(
        event_type: "delivered",
        from_status: from,
        to_status: "delivered",
        actor: actor,
        notes: notes,
        metadata: {
          "delivered_at" => order.delivered_at.iso8601
        }
      )
      Notifications.deliver_later("order_delivered", order)

      order
    end
  end

  private

  def self.authorize_admin_actor!(order, actor)
    return if actor == :system

    unless actor.is_a?(User) && actor.store_team? && actor.org_id == order.org_id
      raise FulfillmentError.new("Actor is not authorized to fulfill orders for this store", :forbidden)
    end
  end

  def self.validate_tracking_data!(carrier_name, tracking_number, tracking_url)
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
