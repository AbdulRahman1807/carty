# app/serializer/review_blueprint.rb
# frozen_string_literal: true

class ReviewBlueprint < Blueprinter::Base
  identifier :id

  fields :product_id, :rating, :title, :body, :status, :is_verified_purchase, :created_at, :updated_at

  field :customer_name do |review|
    review.user&.name.presence || "Customer"
  end

  view :admin do
    fields :org_id, :user_id, :moderated_at, :moderated_by_id, :moderation_note
    association :user, blueprint: UserBlueprint
  end
end
