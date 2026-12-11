# app/serializer/order_return_blueprint.rb
# frozen_string_literal: true

class OrderReturnBlueprint < Blueprinter::Base
  identifier :id

  fields :order_id, :status, :reason, :customer_note, :refund_amount, :requested_at, :actioned_at, :received_at, :created_at

  field :return_items do |order_return|
    # Preloaded with their order items by the order list; loaded here for a single order.
    items = order_return.order_return_items
    items = items.includes(:order_item) unless items.loaded?
    items.map do |item|
      {
        id: item.id,
        order_item_id: item.order_item_id,
        product_name: item.order_item&.product_name,
        quantity: item.quantity,
        price: item.order_item&.price,
        reason: item.reason,
      }
    end
  end

  view :customer do
    # Customer view: Exclude internal admin notes
  end

  view :admin do
    fields :admin_notes
    field :customer do |order_return|
      if order_return.user
        {
          id: order_return.user.id,
          name: order_return.user.name,
          email: order_return.user.email_address,
        }
      end
    end
    field :actioned_by do |order_return|
      if order_return.actioned_by
        {
          id: order_return.actioned_by.id,
          name: order_return.actioned_by.name,
          role: order_return.actioned_by.role,
        }
      end
    end
    field :received_by do |order_return|
      if order_return.received_by
        {
          id: order_return.received_by.id,
          name: order_return.received_by.name,
          role: order_return.received_by.role,
        }
      end
    end
  end
end
