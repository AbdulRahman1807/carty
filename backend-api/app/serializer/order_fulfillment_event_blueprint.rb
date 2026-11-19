# app/serializer/order_fulfillment_event_blueprint.rb
# frozen_string_literal: true

class OrderFulfillmentEventBlueprint < Blueprinter::Base
  identifier :id

  fields :event_type, :from_status, :to_status, :created_at

  # Customer timeline view: Safe, curated, sanitized description; internal admin notes and metadata are hidden
  view :customer do
    field :message do |event|
      event.customer_description
    end
    field :occurred_at do |event|
      event.created_at
    end
  end

  # Admin view: Complete audit trail with actor details, internal notes, and raw metadata
  view :admin do
    fields :notes, :metadata
    field :occurred_at do |event|
      event.created_at
    end
    field :actor do |event|
      if event.user
        {
          id: event.user.id,
          name: event.user.name,
          email: event.user.email_address,
          role: event.user.role,
        }
      else
        {
          id: nil,
          name: "System",
          role: "system",
        }
      end
    end
  end
end
