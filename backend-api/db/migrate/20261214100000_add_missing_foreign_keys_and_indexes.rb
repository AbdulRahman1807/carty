# The two "conflicting" columns of reconciliation anomalies had no foreign keys, and three columns
# that are joined or filtered on had no index. Built without blocking writes.
class AddMissingForeignKeysAndIndexes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    add_index :reconciliation_anomalies, :conflicting_payment_id, algorithm: :concurrently, if_not_exists: true
    add_index :reconciliation_anomalies, :conflicting_refund_operation_id, algorithm: :concurrently, if_not_exists: true
    add_index :reconciliation_anomaly_resolutions, :admin_user_id, algorithm: :concurrently, if_not_exists: true

    add_conflicting_reference :payments, :conflicting_payment_id
    add_conflicting_reference :refund_operations, :conflicting_refund_operation_id
  end

  def down
    remove_foreign_key :reconciliation_anomalies, column: :conflicting_payment_id, if_exists: true
    remove_foreign_key :reconciliation_anomalies, column: :conflicting_refund_operation_id, if_exists: true
    remove_index :reconciliation_anomalies, :conflicting_payment_id, if_exists: true
    remove_index :reconciliation_anomalies, :conflicting_refund_operation_id, if_exists: true
    remove_index :reconciliation_anomaly_resolutions, :admin_user_id, if_exists: true
  end

  private

  # Added unvalidated, then validated, so the table isn't locked while its rows are checked.
  def add_conflicting_reference(table, column)
    execute <<~SQL.squish
      UPDATE reconciliation_anomalies SET #{column} = NULL
      WHERE #{column} IS NOT NULL AND NOT EXISTS (SELECT 1 FROM #{table} WHERE #{table}.id = reconciliation_anomalies.#{column})
    SQL
    add_foreign_key :reconciliation_anomalies, table, column: column, on_delete: :restrict, validate: false, if_not_exists: true
    validate_foreign_key :reconciliation_anomalies, column: column
  end
end
