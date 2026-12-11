# app/serializer/order_blueprint.rb
# frozen_string_literal: true

class OrderBlueprint < Blueprinter::Base
  identifier :id

  fields :order_number, :status, :payment_status, :subtotal, :discount, :tax, :shipping_fee, :total,
         :coupon_id, :coupon_code, :pricing_details, :carrier_name, :tracking_number, :tracking_url,
         :shipped_at, :delivered_at, :cancelled_at, :cancellation_reason, :created_at, :expires_at,
         :invoice_number, :invoiced_at, :payment_method

  # What the courier collects in cash at the door (zero unless an unpaid cash-on-delivery order).
  field(:amount_due_on_delivery) { |order| order.amount_due_on_delivery }

  field :is_expired do |order|
    order.expired?
  end

  # Paid at checkout, not yet confirmed by the bank: show it as being confirmed, not as unpaid.
  field(:payment_awaiting_capture) { |order| order.payment_awaiting_capture? }

  field :guest_token, if: ->(_field_name, order, _options) { order.respond_to?(:raw_guest_token) && order.raw_guest_token.present? } do |order|
    order.raw_guest_token
  end

  field :shipping_address do |order|
    begin
      JSON.parse(order.shipping_address || "{}")
    rescue JSON::ParserError
      {}
    end
  end

  association :user, blueprint: UserBlueprint, if: ->(_field_name, order, options) {
    options[:view] == :admin || !order.guest?
  }
  association :order_items, blueprint: OrderItemBlueprint
  association :credit_notes, blueprint: CreditNoteBlueprint

  # For the customer's account: whether (and what) they can still return, and their requests.
  field :return_options do |order|
    order.return_options
  end
  association :order_returns, blueprint: OrderReturnBlueprint, view: :customer

  view :admin do
    # What the status buttons offer, from the order lifecycle (Order#team_next_statuses).
    field(:next_statuses) { |order, _options| order.team_next_statuses }
    # Whether the team can record that the courier brought the parcel back undelivered.
    field(:can_return_to_origin) { |order, _options| order.may_return_to_origin? }
    association :order_fulfillment_events, blueprint: OrderFulfillmentEventBlueprint, view: :admin
    association :order_returns, blueprint: OrderReturnBlueprint, view: :admin
    association :payments, blueprint: PaymentBlueprint, view: :admin
    association :refund_operations, blueprint: RefundOperationBlueprint
  end
end
