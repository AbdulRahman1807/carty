# frozen_string_literal: true

# "Tell me when it's back": a signed-in customer's request to be emailed once when a sold-out size
# can be bought again. notified_at is set when the email is queued, which closes the alert.
class CreateStockAlerts < ActiveRecord::Migration[8.0]
  def change
    create_table :stock_alerts do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :product, null: false, foreign_key: { on_delete: :cascade }
      t.references :product_variant, null: false, foreign_key: { on_delete: :cascade }
      t.datetime :notified_at
      t.timestamps
    end

    # One open alert per customer and size; a notified one stays as a record, and asking again opens a new one.
    add_index :stock_alerts, [:user_id, :product_variant_id], unique: true, where: "notified_at IS NULL", name: "index_stock_alerts_one_open_per_variant"
    add_index :stock_alerts, :product_variant_id, where: "notified_at IS NULL", name: "index_stock_alerts_open"
  end
end
