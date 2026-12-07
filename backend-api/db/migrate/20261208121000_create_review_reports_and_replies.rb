# frozen_string_literal: true

# Shoppers can report a published review to the team, and the store can answer a review in public.
class CreateReviewReportsAndReplies < ActiveRecord::Migration[8.0]
  def change
    create_table :review_reports do |t|
      t.references :review, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :reason, null: false
      t.text :note
      # Set when the team decides about the review; a report is "open" until then.
      t.datetime :resolved_at
      t.timestamps
    end
    add_index :review_reports, [:review_id, :user_id], unique: true
    add_index :review_reports, :review_id, where: "resolved_at IS NULL", name: "index_review_reports_open"

    change_table :reviews, bulk: true do |t|
      t.text :reply_body
      t.datetime :replied_at
      t.references :replied_by, foreign_key: { to_table: :users, on_delete: :nullify }
    end
  end
end
