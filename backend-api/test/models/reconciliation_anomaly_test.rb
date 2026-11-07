# test/models/reconciliation_anomaly_test.rb
# frozen_string_literal: true

require "test_helper"

class ReconciliationAnomalyTest < ActiveSupport::TestCase
  setup do
    ensure_reconciliation_anomaly_trigger!
    @order = orders(:one) rescue Order.first
    @payment = payments(:one) rescue Payment.first
    @refund_op = refund_operations(:one) rescue RefundOperation.first
  end

  def ensure_reconciliation_anomaly_trigger!
    ActiveRecord::Base.connection.execute(<<~SQL.squish)
      CREATE OR REPLACE FUNCTION fn_prevent_reconciliation_anomalies_mutation()
      RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION 'reconciliation_anomalies is an append-only ledger. UPDATE and DELETE operations are forbidden.';
      END;
      $$ LANGUAGE plpgsql;

      DROP TRIGGER IF EXISTS trg_reconciliation_anomalies_append_only ON reconciliation_anomalies;
      CREATE TRIGGER trg_reconciliation_anomalies_append_only
      BEFORE UPDATE OR DELETE ON reconciliation_anomalies
      FOR EACH ROW
      EXECUTE FUNCTION fn_prevent_reconciliation_anomalies_mutation();
    SQL
  end

  test "creates anomaly and enforces model-level immutability" do
    anomaly = ReconciliationAnomaly.create!(
      gateway_refund_id: "rfnd_test_123",
      anomaly_type: "unique_gateway_refund_id_collision",
      reason: "Test collision reason",
      details: { "foo" => "bar" },
      existing_payment_id: @payment&.id,
      existing_refund_operation_id: @refund_op&.id
    )

    assert anomaly.persisted?
    assert anomaly.readonly?

    # Verify update of read-only attributes is blocked
    assert_raises(ActiveRecord::ReadonlyAttributeError) do
      anomaly.update!(reason: "Changed reason")
    end

    # Verify destroy is blocked by callback
    assert_raises(ActiveRecord::RecordNotDestroyed) do
      anomaly.destroy!
    end
  end

  test "enforces database-level append-only trigger" do
    anomaly = ReconciliationAnomaly.create!(
      gateway_refund_id: "rfnd_db_trigger_test",
      anomaly_type: "trigger_test"
    )

    # Direct SQL UPDATE must be rejected by PostgreSQL trigger
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        "UPDATE reconciliation_anomalies SET reason = 'hacked' WHERE id = #{anomaly.id}"
      )
    end

    # Direct SQL DELETE must be rejected by PostgreSQL trigger
    assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute(
        "DELETE FROM reconciliation_anomalies WHERE id = #{anomaly.id}"
      )
    end
  end

  test "allows appending investigation resolution entries" do
    anomaly = ReconciliationAnomaly.create!(
      gateway_refund_id: "rfnd_resolution_test",
      anomaly_type: "resolution_test"
    )

    resolution = anomaly.reconciliation_anomaly_resolutions.create!(
      resolution_action: "manual_override_confirmed",
      notes: "Investigated by financial engineering. Confirmed provider race."
    )

    assert resolution.persisted?
    assert_equal 1, anomaly.reconciliation_anomaly_resolutions.count

    # Resolution is also append-only
    assert_raises(ActiveRecord::ReadonlyAttributeError) do
      resolution.update!(notes: "Mutated notes")
    end

    assert_raises(ActiveRecord::RecordNotDestroyed) do
      resolution.destroy!
    end
  end
end
