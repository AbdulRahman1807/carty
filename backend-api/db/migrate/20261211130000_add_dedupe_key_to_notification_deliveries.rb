# An email type that can rightly be sent more than once about the same record (a payment-review
# alert: an order can be flagged, resolved and flagged again) says which occurrence it is about in
# dedupe_key; at most one delivery per type, record and key. Every other type leaves it "", so it
# is still sent at most once per record.
class AddDedupeKeyToNotificationDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :notification_deliveries, :dedupe_key, :string, null: false, default: ""
    remove_index :notification_deliveries, %i[notification_type record_type record_id],
                 name: "index_notification_deliveries_unique", unique: true
    add_index :notification_deliveries, %i[notification_type record_type record_id dedupe_key],
              name: "index_notification_deliveries_unique", unique: true
  end
end
