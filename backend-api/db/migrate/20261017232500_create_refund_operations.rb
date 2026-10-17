class CreateRefundOperations < ActiveRecord::Migration[8.0]
  def change
    create_table :refund_operations do |t|
      t.references :payment, null: false, foreign_key: true
      t.references :requested_by, null: true, foreign_key: { to_table: :users }
      t.string :gateway_refund_id
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.string :currency, default: "INR"
      t.string :status, default: "requested", null: false
      t.string :idempotency_key, null: false
      t.string :reason
      t.jsonb :gateway_response
      t.text :last_error

      t.timestamps
    end

    add_index :refund_operations, :idempotency_key, unique: true
    add_index :refund_operations, :gateway_refund_id
    add_index :refund_operations, :status
  end
end
