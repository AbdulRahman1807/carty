# db/migrate/20261018224500_create_reviews_and_add_rating_to_products.rb
# frozen_string_literal: true

class CreateReviewsAndAddRatingToProducts < ActiveRecord::Migration[8.0]
  def change
    # 1. Product rating cache columns
    unless column_exists?(:products, :reviews_count)
      add_column :products, :reviews_count, :integer, default: 0, null: false
    end

    unless column_exists?(:products, :average_rating)
      add_column :products, :average_rating, :decimal, precision: 3, scale: 2, default: 0.0, null: false
    end

    # 2. Reviews table
    create_table :reviews do |t|
      t.bigint :org_id, null: false
      t.bigint :product_id, null: false
      t.bigint :user_id, null: false
      t.integer :rating, null: false
      t.string :title
      t.text :body, null: false
      t.string :status, default: "pending", null: false
      t.boolean :is_verified_purchase, default: false, null: false
      t.datetime :moderated_at
      t.bigint :moderated_by_id
      t.text :moderation_note

      t.timestamps
    end

    # 3. Indexes
    add_index :reviews, [:product_id, :user_id], unique: true, name: "index_reviews_on_product_id_and_user_id"
    add_index :reviews, [:product_id, :status], name: "index_reviews_on_product_id_and_status"
    add_index :reviews, [:org_id, :status], name: "index_reviews_on_org_id_and_status"
    add_index :reviews, :user_id, name: "index_reviews_on_user_id"
    add_index :reviews, :moderated_by_id, name: "index_reviews_on_moderated_by_id"

    # 4. Check constraints
    execute <<-SQL
      ALTER TABLE reviews
      ADD CONSTRAINT check_reviews_rating_range
      CHECK (rating >= 1 AND rating <= 5);

      ALTER TABLE reviews
      ADD CONSTRAINT check_reviews_status_inclusion
      CHECK (status IN ('pending', 'approved', 'rejected'));
    SQL
  end
end
