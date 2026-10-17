class AddRecoveryFieldsToNotificationDeliveries < ActiveRecord::Migration[8.0]
  def change
    add_column :notification_deliveries, :attempts_count, :integer, default: 0, null: false
    add_column :notification_deliveries, :last_attempted_at, :datetime
    add_column :notification_deliveries, :last_error, :text

    add_index :notification_deliveries, [:status, :last_attempted_at],
              name: "index_notification_deliveries_status_and_attempted"
  end
end
