# db/migrate/20261107120000_add_reconciliation_lease_discrepancy_and_audit_fields.rb
# frozen_string_literal: true

class AddReconciliationLeaseDiscrepancyAndAuditFields < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    # 1. Columns added to refund_operations
    add_column :refund_operations, :reconciliation_attempts_count, :integer, default: 0, null: false
    add_column :refund_operations, :last_reconciliation_attempted_at, :datetime
    add_column :refund_operations, :last_gateway_observed_at, :datetime
    add_column :refund_operations, :observation_generation, :integer, default: 0, null: false
    add_column :refund_operations, :next_reconciliation_at, :datetime
    add_column :refund_operations, :last_gateway_status, :string
    add_column :refund_operations, :claim_token, :string
    add_column :refund_operations, :claim_started_at, :datetime
    add_column :refund_operations, :claim_expires_at, :datetime
    add_column :refund_operations, :financial_discrepancy, :boolean, default: false, null: false
    add_column :refund_operations, :discrepancy_amount, :decimal, precision: 12, scale: 2
    add_column :refund_operations, :requires_manual_review, :boolean, default: false, null: false
    add_column :refund_operations, :manual_review_reason, :text

    # 2. Columns added to payments
    add_column :payments, :financial_discrepancy, :boolean, default: false, null: false
    add_column :payments, :requires_manual_review, :boolean, default: false, null: false
    add_column :payments, :last_refund_audited_at, :datetime

    # 3. Table for durable reconciliation anomalies
    create_table :reconciliation_anomalies do |t|
      t.string :gateway_refund_id, null: false
      t.bigint :existing_refund_operation_id
      t.bigint :existing_payment_id
      t.bigint :conflicting_refund_operation_id
      t.bigint :conflicting_payment_id
      t.string :anomaly_type, null: false
      t.text :reason
      t.jsonb :details
      t.timestamps
    end
    add_index :reconciliation_anomalies, :gateway_refund_id, algorithm: :concurrently
    add_index :reconciliation_anomalies, :created_at, algorithm: :concurrently

    add_foreign_key :reconciliation_anomalies, :refund_operations,
                    column: :existing_refund_operation_id, on_delete: :restrict
    add_foreign_key :reconciliation_anomalies, :payments,
                    column: :existing_payment_id, on_delete: :restrict

    # 4. Table for operator anomaly resolutions
    create_table :reconciliation_anomaly_resolutions do |t|
      t.bigint :reconciliation_anomaly_id, null: false
      t.bigint :admin_user_id
      t.string :resolution_action, null: false
      t.text :notes, null: false
      t.timestamps
    end
    add_index :reconciliation_anomaly_resolutions, :reconciliation_anomaly_id, algorithm: :concurrently
    add_foreign_key :reconciliation_anomaly_resolutions, :reconciliation_anomalies, on_delete: :restrict

    # 5. Database trigger preventing mutation of reconciliation_anomalies
    execute <<-SQL.squish
      CREATE OR REPLACE FUNCTION prevent_reconciliation_anomalies_mutation()
      RETURNS TRIGGER AS $$
      BEGIN
        RAISE EXCEPTION 'reconciliation_anomalies table is append-only. UPDATE and DELETE are prohibited.'
          USING ERRCODE = 'check_violation';
      END;
      $$ LANGUAGE plpgsql;

      CREATE TRIGGER trg_reconciliation_anomalies_append_only
      BEFORE UPDATE OR DELETE ON reconciliation_anomalies
      FOR EACH ROW EXECUTE FUNCTION prevent_reconciliation_anomalies_mutation();
    SQL

    # 6. Table for concurrency-safe hourly audit rate limits
    create_table :audit_rate_limits do |t|
      t.datetime :bucket_hour, null: false
      t.integer :requests_count, default: 0, null: false
      t.timestamps
    end
    add_index :audit_rate_limits, :bucket_hour, unique: true, algorithm: :concurrently

    # 7. Partial Indexes on refund_operations
    add_index :refund_operations, [:status, :claim_expires_at, :next_reconciliation_at],
              name: "index_refund_operations_on_claim_poll",
              where: "status IN ('submitted', 'reconciliation_needed', 'rate_limited')",
              algorithm: :concurrently

    add_index :refund_operations, :requires_manual_review,
              name: "index_refund_operations_on_manual_review",
              where: "requires_manual_review = TRUE",
              algorithm: :concurrently

    add_index :refund_operations, :financial_discrepancy,
              name: "index_refund_operations_on_discrepancy",
              where: "financial_discrepancy = TRUE",
              algorithm: :concurrently

    # NOTE: index_refund_operations_on_unique_gateway_refund_id was already created
    # in baseline migration 20261106120000; verified in schema.rb line 348.

    # 8. Indexes on payments
    add_index :payments, [:status, :last_refund_audited_at],
              name: "index_payments_on_refund_audit_rotation",
              where: "status IN ('completed', 'partially_refunded', 'refunded')",
              algorithm: :concurrently

    add_index :payments, :financial_discrepancy,
              name: "index_payments_on_financial_discrepancy",
              where: "financial_discrepancy = TRUE",
              algorithm: :concurrently

    add_index :payments, :requires_manual_review,
              name: "index_payments_on_requires_manual_review",
              where: "requires_manual_review = TRUE",
              algorithm: :concurrently
  end

  def down
    remove_index :payments, name: "index_payments_on_requires_manual_review", algorithm: :concurrently
    remove_index :payments, name: "index_payments_on_financial_discrepancy", algorithm: :concurrently
    remove_index :payments, name: "index_payments_on_refund_audit_rotation", algorithm: :concurrently

    remove_index :refund_operations, name: "index_refund_operations_on_discrepancy", algorithm: :concurrently
    remove_index :refund_operations, name: "index_refund_operations_on_manual_review", algorithm: :concurrently
    remove_index :refund_operations, name: "index_refund_operations_on_claim_poll", algorithm: :concurrently

    remove_index :audit_rate_limits, :bucket_hour, algorithm: :concurrently
    drop_table :audit_rate_limits

    execute <<-SQL.squish
      DROP TRIGGER IF EXISTS trg_reconciliation_anomalies_append_only ON reconciliation_anomalies;
      DROP FUNCTION IF EXISTS prevent_reconciliation_anomalies_mutation();
    SQL

    remove_foreign_key :reconciliation_anomaly_resolutions, :reconciliation_anomalies
    remove_index :reconciliation_anomaly_resolutions, :reconciliation_anomaly_id, algorithm: :concurrently
    drop_table :reconciliation_anomaly_resolutions

    remove_foreign_key :reconciliation_anomalies, column: :existing_payment_id
    remove_foreign_key :reconciliation_anomalies, column: :existing_refund_operation_id
    remove_index :reconciliation_anomalies, :created_at, algorithm: :concurrently
    remove_index :reconciliation_anomalies, :gateway_refund_id, algorithm: :concurrently
    drop_table :reconciliation_anomalies

    remove_column :payments, :last_refund_audited_at
    remove_column :payments, :requires_manual_review
    remove_column :payments, :financial_discrepancy

    remove_column :refund_operations, :manual_review_reason
    remove_column :refund_operations, :requires_manual_review
    remove_column :refund_operations, :discrepancy_amount
    remove_column :refund_operations, :financial_discrepancy
    remove_column :refund_operations, :claim_expires_at
    remove_column :refund_operations, :claim_started_at
    remove_column :refund_operations, :claim_token
    remove_column :refund_operations, :last_gateway_status
    remove_column :refund_operations, :next_reconciliation_at
    remove_column :refund_operations, :observation_generation
    remove_column :refund_operations, :last_gateway_observed_at
    remove_column :refund_operations, :last_reconciliation_attempted_at
    remove_column :refund_operations, :reconciliation_attempts_count
  end
end
