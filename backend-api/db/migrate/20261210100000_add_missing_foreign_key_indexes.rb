# frozen_string_literal: true

# Foreign key columns with no index of their own (nor as the first column of another), so
# deleting or looking up a parent row scans the whole child table.
class AddMissingForeignKeyIndexes < ActiveRecord::Migration[8.0]
  def change
    add_index :cart_items, :product_variant_id
    add_index :coupon_redemptions, :user_id
    add_index :order_items, :product_id
    add_index :order_items, :product_variant_id
    add_index :reconciliation_anomalies, :existing_payment_id
    add_index :reconciliation_anomalies, :existing_refund_operation_id
  end
end
