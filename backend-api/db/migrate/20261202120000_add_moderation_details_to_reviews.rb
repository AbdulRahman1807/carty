# frozen_string_literal: true

# reviews.rejection_reason: why the team rejected a review, from a fixed list of rules (never
# that it is negative), so the customer and the team both see the reason.
# reviews.edited_at: when the customer last changed their review's text or rating, so a published
# review that was edited says so (IS 19000:2022).
class AddModerationDetailsToReviews < ActiveRecord::Migration[8.0]
  def change
    change_table :reviews, bulk: true do |t|
      t.string :rejection_reason
      t.datetime :edited_at
    end
  end
end
