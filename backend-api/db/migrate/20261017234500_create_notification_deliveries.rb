class CreateNotificationDeliveries < ActiveRecord::Migration[8.0]
  def change
    create_table :notification_deliveries do |t|
      t.string :notification_type, null: false
      t.string :record_type, null: false
      t.bigint :record_id, null: false
      t.string :recipient, null: false
      t.string :status, null: false, default: "pending"
      t.jsonb :metadata, default: {}
      t.datetime :delivered_at

      t.timestamps
    end

    add_index :notification_deliveries, [:notification_type, :record_type, :record_id],
              unique: true,
              name: "index_notification_deliveries_unique"
    add_index :notification_deliveries, :recipient
    add_index :notification_deliveries, [:record_type, :record_id]
  end
end
