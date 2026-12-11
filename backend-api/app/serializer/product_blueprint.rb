class ProductBlueprint < Blueprinter::Base
  identifier :id

  fields :org_id,
         :name,
         :slug,
         :description,
         :status,
         :category_id,
         :image_url,
         :reviews_count,
         :average_rating,
         :gst_rate,
         :hsn_code,
         :option_names,
         :created_at,
         :updated_at

  association :category, blueprint: CategoryBlueprint
  # Sizes switched off are for the store team's eyes only (`include_inactive: true`): they would
  # otherwise be sent to every shopper. Filtered in Ruby so the variants loaded with the products
  # are used, with no query per product.
  field :variants do |product, options|
    variants = product.variants
    variants = variants.select(&:is_active) unless options[:include_inactive]
    ::ProductVariantBlueprint.render_as_hash(variants)
  end
  association :product_attributes, blueprint: ::ProductAttributeBlueprint

  # Uploaded images in responsive sizes and formats (ResponsiveImage). A product that only has
  # a legacy external image_url gets it as a single plain image.
  def self.images(product)
    if product.images.attached?
      product.images.attachments.map { |attachment| ResponsiveImage.new(attachment, :product).as_json }
    elsif product.image_url.present?
      [{ id: 0, url: product.image_url, thumbnail_url: product.image_url, width: nil, height: nil, srcset: {} }]
    else
      []
    end
  end

  field(:images) { |product| images(product) }
end
