# frozen_string_literal: true

# A customer's saved products. Until now the wishlist lived in the browser's localStorage, so
# everyone using one browser shared it and it never followed a customer to another device.
class CreateWishlistItems < ActiveRecord::Migration[8.0]
  def change
    create_table :wishlist_items do |t|
      t.references :user, null: false, foreign_key: true
      t.references :product, null: false, foreign_key: true
      t.timestamps
    end

    add_index :wishlist_items, [:user_id, :product_id], unique: true
  end
end
