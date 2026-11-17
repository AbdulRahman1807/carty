# frozen_string_literal: true

class CollectionBlueprint < Blueprinter::Base
  identifier :id

  fields :name, :slug, :description

  field :image do |collection|
    ResponsiveImage.new(collection.image.attachment, :category).as_json if collection.image.attached?
  end

  # What the admin edits: the kind, rules, sort order and visibility, plus how many products the
  # collection holds right now.
  view :admin do
    fields :kind, :rules, :sort_order, :is_active, :created_at, :updated_at

    field :product_count do |collection|
      collection.products_scope.count(:id)
    end
  end
end
