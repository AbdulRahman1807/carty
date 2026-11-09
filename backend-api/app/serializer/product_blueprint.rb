class ProductBlueprint < Blueprinter::Base
  identifier :id

  fields :org_id,
         :name,
         :description,
         :status,
         :category_id,
         :image_url,
         :reviews_count,
         :average_rating,
         :gst_rate,
         :hsn_code,
         :created_at,
         :updated_at

  association :category, blueprint: CategoryBlueprint
  association :variants, blueprint: ::ProductVariantBlueprint
  association :product_attributes, blueprint: ::ProductAttributeBlueprint

  field :images do |product|
    if product.images.attached?
      product.images.attachments.map do |attachment|
        {
          id: attachment.id,
          url: Rails.application.routes.url_helpers.rails_blob_url(attachment)
        }
      end
    elsif product.image_url.present?
      [
        {
          id: 0,
          url: product.image_url
        }
      ]
    else
      []
    end
  end
end