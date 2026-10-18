class CreateCouponsAndRedemptions < ActiveRecord::Migration[8.0]
  def change
    create_table :coupons do |t|
      t.bigint :org_id, null: false
      t.string :code, null: false
      t.string :description
      t.string :discount_type, null: false
      t.decimal :discount_value, precision: 10, scale: 2, null: false
      t.decimal :min_subtotal, precision: 12, scale: 2, default: 0.0, null: false
      t.decimal :max_discount, precision: 12, scale: 2
      t.datetime :starts_at
      t.datetime :expires_at
      t.integer :max_redemptions
      t.integer :max_redemptions_per_user, default: 1, null: false
      t.integer :redemptions_count, default: 0, null: false
      t.boolean :is_active, default: true, null: false
      t.bigint :category_id

      t.timestamps
    end

    add_index :coupons, [:org_id, :code], unique: true
    add_index :coupons, :org_id
    add_index :coupons, [:is_active, :starts_at, :expires_at]
    add_index :coupons, :category_id

    create_table :coupon_redemptions do |t|
      t.bigint :coupon_id, null: false
      t.bigint :order_id, null: false
      t.bigint :user_id, null: false
      t.decimal :discount_amount, precision: 12, scale: 2, null: false
      t.string :status, default: "reserved", null: false

      t.timestamps
    end

    add_index :coupon_redemptions, :order_id, unique: true
    add_index :coupon_redemptions, [:coupon_id, :user_id, :status]
    add_index :coupon_redemptions, [:coupon_id, :status]

    add_column :orders, :coupon_id, :bigint unless column_exists?(:orders, :coupon_id)
    add_column :orders, :coupon_code, :string unless column_exists?(:orders, :coupon_code)
    add_index :orders, :coupon_id unless index_exists?(:orders, :coupon_id)
  end
end
