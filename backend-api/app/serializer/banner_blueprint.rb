# frozen_string_literal: true

class BannerBlueprint < Blueprinter::Base
  identifier :id

  fields :title, :subtitle, :button_label, :link_url

  field :image do |banner|
    ResponsiveImage.new(banner.image.attachment, :banner).as_json if banner.image.attached?
  end

  field :mobile_image do |banner|
    ResponsiveImage.new(banner.mobile_image.attachment, :banner_mobile).as_json if banner.mobile_image.attached?
  end

  view :admin do
    fields :position, :starts_at, :ends_at, :is_active, :updated_at

    field(:status) { |record| record.schedule_status }
  end
end
