class OrderItemBlueprint < Blueprinter::Base
  identifier :id

  fields :product_id, :product_variant_id, :product_name, :price, :quantity, :total, :gst_rate, :hsn_code

  field :variant_name do |item|
    item.variant_name
  end

  field :product_description do |item|
    item.product_description
  end

  association :product, blueprint: ProductBlueprint
end
