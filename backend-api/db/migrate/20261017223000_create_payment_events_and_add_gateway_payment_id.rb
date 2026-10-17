class CreatePaymentEventsAndAddGatewayPaymentId < ActiveRecord::Migration[8.0]
  def change
    add_column :payments, :gateway_payment_id, :string
    add_index :payments, :gateway_payment_id

    create_table :payment_events do |t|
      t.string :event_id, null: false
      t.string :event_type, null: false
      t.references :payment, foreign_key: true, null: true
      t.string :status, default: "processed"
      t.jsonb :payload
      t.text :error_message

      t.timestamps
    end

    add_index :payment_events, :event_id, unique: true
  end
end
