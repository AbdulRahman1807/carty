# frozen_string_literal: true

# A guest checkout has no account, so its review can't belong to a user: reviews now belong to the
# order they came from, and user_id may be empty. Every new review records its order, accounts'
# included, so a review always says which delivered order let it be written.
#
# One review per product per order. (The unique index on product and user stays for accounts;
# rows without a user don't collide with each other.)
class LetReviewsBelongToAnOrder < ActiveRecord::Migration[8.0]
  def change
    change_table :reviews, bulk: true do |t|
      t.change_null :user_id, true
      t.references :order, foreign_key: true, index: false
    end
    add_index :reviews, [:order_id, :product_id], unique: true, where: "order_id IS NOT NULL",
                                                   name: "index_reviews_on_order_id_and_product_id"
  end
end
