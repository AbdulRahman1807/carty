class AddOrderLifecycleAndPaymentIdempotency < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :expires_at, :datetime
    add_column :orders, :inventory_released, :boolean, default: false, null: false

    # Partial unique index to ensure at most one active pending payment attempt per order
    add_index :payments, :order_id, unique: true, where: "status = 'pending'", name: "index_unique_pending_payment_per_order"
  end
end
