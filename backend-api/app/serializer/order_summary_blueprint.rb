# frozen_string_literal: true

# One line of the store team's order list (Orders page, Dashboard): what the list shows. The
# whole order (items, payments, returns, timeline) comes from GET /orders/:id when it's opened.
class OrderSummaryBlueprint < Blueprinter::Base
  identifier :id

  fields :order_number, :status, :payment_status, :payment_method, :total, :created_at

  field :shipping_address do |order|
    JSON.parse(order.shipping_address || "{}")
  rescue JSON::ParserError
    {}
  end

  association :user, blueprint: UserBlueprint
end
