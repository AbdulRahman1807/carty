class ProductVariantBlueprint < Blueprinter::Base
  identifier :id

  fields :name, :sku, :price, :mrp, :stock, :is_active
end
