class ProductAttributeBlueprint < Blueprinter::Base
  identifier :id

  fields :key, :value, :product_field_id

  view :product_page do
    field(:unit) { |row| row.product_field&.unit }
  end
end
