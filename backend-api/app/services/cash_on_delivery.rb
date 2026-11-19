# frozen_string_literal: true

# Cash on delivery: the customer pays the courier in cash when the parcel arrives.
#
# The store turns it on in Settings (business_settings "cod_enabled"), optionally with a
# largest order total it will send unpaid ("cod_max_order_value"). An order placed this way is
# confirmed straight away (OrderPlacement), its GST invoice is issued when it ships (Order), and
# it becomes paid when the store marks it delivered: the courier has collected the total, which
# is recorded as a cash payment here. If the courier can't deliver, the parcel comes back and
# the order is cancelled with nothing to refund (OrderFulfillmentService.return_to_origin!).
module CashOnDelivery
  Availability = Data.define(:available, :reason) do
    def as_json(*) = { available: available, reason: reason }
  end

  module_function

  def enabled?(organization)
    ActiveModel::Type::Boolean.new.cast(organization&.effective_business_settings&.dig("cod_enabled")) == true
  end

  # The largest order total the store sends unpaid, or nil for no limit.
  def max_order_value(organization)
    value = organization&.effective_business_settings&.dig("cod_max_order_value")
    value.blank? ? nil : BigDecimal(value.to_s, exception: false)
  end

  # Whether this order may be paid in cash on delivery, and if not, why (shown at checkout).
  # address: the delivery address hash (string or symbol keys), when known.
  def availability(organization:, total:, address: nil)
    return Availability.new(available: false, reason: "Cash on delivery isn't offered by this store") unless enabled?(organization)

    addr = (address || {}).to_h.stringify_keys
    country = addr["country"].to_s.strip.upcase.presence || "IN"
    return Availability.new(available: false, reason: "Cash on delivery is only available for deliveries in India") unless country == "IN"

    amount = BigDecimal(total.to_s, exception: false) || BigDecimal("0")
    return Availability.new(available: false, reason: "Nothing to pay on delivery for this order") unless amount.positive?

    limit = max_order_value(organization)
    if limit && amount > limit
      return Availability.new(available: false, reason: "Cash on delivery is available for orders up to #{Inr.format(limit)}")
    end

    if address && (addr["phone"].presence || addr["phone_number"].presence).blank?
      return Availability.new(available: false, reason: "Add a phone number to the delivery address so the courier can call before delivering")
    end

    Availability.new(available: true, reason: nil)
  end

  # The courier collected the total at the door: records it as the order's cash payment and
  # marks the order paid. Called by OrderFulfillmentService.deliver! under the order row lock,
  # just before the order is saved as delivered. Does nothing if the order is already paid.
  def record_collection!(order, actor:)
    return nil unless order.cash_on_delivery? && order.unpaid? && order.total.to_d.positive?

    payment = order.payments.new(
      provider: "cash_on_delivery",
      payment_reference: "cod_#{order.order_number}",
      amount: order.total,
      currency: "INR",
      gateway_response: { "collected_by" => order.carrier_name.presence, "tracking_number" => order.tracking_number.presence }.compact
    )
    payment.complete!
    order.receive_payment
    order.record_fulfillment_event!(
      event_type: "payment_collected",
      to_status: order.status,
      actor: actor,
      notes: "Cash collected on delivery",
      metadata: { "payment_id" => payment.id, "amount" => Inr.decimal(payment.amount) }
    )
    payment
  end
end
