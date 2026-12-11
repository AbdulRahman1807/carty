class OrderItemBlueprint < Blueprinter::Base
  identifier :id

  fields :product_id, :product_variant_id, :product_name, :price, :quantity, :total, :gst_rate, :hsn_code

  field :variant_name do |item|
    item.variant_name
  end

  field :product_description do |item|
    item.product_description
  end

  # The product as it is now, for the line's picture and link to its page; not its whole
  # catalogue record (variants, category, specifications), which no order screen shows.
  field :product do |item|
    product = item.product
    { id: product.id, name: product.name, slug: product.slug, images: ProductBlueprint.images(product) } if product
  end
end
