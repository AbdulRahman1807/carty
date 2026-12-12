# frozen_string_literal: true

class ProductFieldBlueprint < Blueprinter::Base
  identifier :id

  fields :key, :label, :kind, :choices, :unit, :filterable, :all_products, :position

  view :admin do
    field(:category_ids) { |product_field| product_field.category_product_fields.map(&:category_id).sort }
    # How many products have a value for it.
    field(:products_count) { |product_field, options| options.fetch(:counts).fetch(product_field.id, 0) }
  end
end
