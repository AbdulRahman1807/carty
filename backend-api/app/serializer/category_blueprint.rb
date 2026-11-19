class CategoryBlueprint < Blueprinter::Base
  identifier :id

  fields :org_id,
         :name,
         :slug,
         :parent_id,
         :is_active,
         :sort_order,
         :created_at,
         :updated_at

  # The image in responsive sizes and formats (ResponsiveImage); image_url is its default URL.
  field :image do |category|
    ResponsiveImage.new(category.image.attachment, :category).as_json if category.image.attached?
  end

  field :image_url do |category|
    ResponsiveImage.new(category.image.attachment, :category).as_json[:url] if category.image.attached?
  end

  field :products_count do |category|
    category.products.size
  end
end
