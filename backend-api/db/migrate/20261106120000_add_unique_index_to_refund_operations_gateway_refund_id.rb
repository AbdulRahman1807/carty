# db/migrate/20261106120000_add_unique_index_to_refund_operations_gateway_refund_id.rb
# frozen_string_literal: true

class AddUniqueIndexToRefundOperationsGatewayRefundId < ActiveRecord::Migration[8.0]
  INDEX_NAME = "index_refund_operations_on_unique_gateway_refund_id"

  def up
    # Pre-flight check: verify no duplicate non-null gateway_refund_id records exist.
    # If duplicates are detected, abort without dropping data to allow manual inspection and reconciliation.
    duplicate_rows = execute(<<-SQL.squish).to_a
      SELECT gateway_refund_id, COUNT(*) AS dup_count
      FROM refund_operations
      WHERE gateway_refund_id IS NOT NULL
      GROUP BY gateway_refund_id
      HAVING COUNT(*) > 1
    SQL

    if duplicate_rows.any?
      dup_details = duplicate_rows.map { |r| "#{r['gateway_refund_id']} (#{r['dup_count']} occurrences)" }.join(", ")
      raise StandardError, "Cannot add unique index: detected duplicate non-NULL gateway_refund_ids in refund_operations: #{dup_details}. " \
                           "Manual reconciliation required before applying this index."
    end

    # Add partial unique index on non-null gateway_refund_ids
    add_index :refund_operations, :gateway_refund_id,
              unique: true,
              where: "gateway_refund_id IS NOT NULL",
              name: INDEX_NAME
  end

  def down
    remove_index :refund_operations, name: INDEX_NAME
  end
end

