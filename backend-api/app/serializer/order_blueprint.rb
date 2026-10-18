class OrderBlueprint < Blueprinter::Base
  identifier :id

  fields :order_number, :status, :payment_status, :subtotal, :discount, :tax, :shipping_fee, :total, :coupon_id, :coupon_code, :pricing_details, :created_at
  field :shipping_address do |order|
    begin
      JSON.parse(order.shipping_address || "{}")
    rescue JSON::ParserError
      {}
    end
  end

  association :user, blueprint: UserBlueprint
  association :order_items, blueprint: OrderItemBlueprint
end
