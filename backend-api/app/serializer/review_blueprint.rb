# app/serializer/review_blueprint.rb
# frozen_string_literal: true

class ReviewBlueprint < Blueprinter::Base
  identifier :id

  fields :product_id, :rating, :title, :body, :status, :is_verified_purchase, :rejection_reason,
         :edited_at, :created_at, :updated_at

  # "Riya S.": first name and last initial, so a review doesn't publish who someone is.
  field :customer_name do |review|
    parts = review.author_name.to_s.split
    next "Customer" if parts.empty?

    parts.size > 1 ? "#{parts.first} #{parts.last[0].upcase}." : parts.first
  end

  # The store's public answer, signed with the store's name.
  fields :reply_body, :replied_at
  field(:reply_author) { |review| review.reply_body ? review.organization&.name : nil }

  view :admin do
    fields :org_id, :user_id, :order_id, :moderated_at, :moderated_by_id, :moderation_note
    # The account's, or for a guest the order's: the team sees who it was.
    fields :author_name, :author_email
    field(:product_name) { |review| review.product&.name }
    field(:product_slug) { |review| review.product&.slug }
    association :user, blueprint: UserBlueprint
    # What shoppers reported and haven't had an answer to yet.
    field :open_reports do |review|
      review.reports.select(&:open?).map { |report| { reason: report.reason, note: report.note, created_at: report.created_at } }
    end
  end
end
