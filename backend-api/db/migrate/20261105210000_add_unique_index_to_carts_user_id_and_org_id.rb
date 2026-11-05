# db/migrate/20261105210000_add_unique_index_to_carts_user_id_and_org_id.rb
# frozen_string_literal: true

class AddUniqueIndexToCartsUserIdAndOrgId < ActiveRecord::Migration[8.0]
  def up
    # Pre-flight check: verify no duplicate (user_id, org_id) records exist.
    # If duplicates are detected, abort without dropping data to allow manual inspection and reconciliation.
    duplicate_rows = execute(<<-SQL.squish)
      SELECT user_id, org_id, COUNT(*) AS dup_count
      FROM carts
      GROUP BY user_id, org_id
      HAVING COUNT(*) > 1
    SQL

    if duplicate_rows.any?
      raise "Cannot create unique index on carts(user_id, org_id): " \
            "detected #{duplicate_rows.count} duplicate (user_id, org_id) pairs in carts table. " \
            "Manual reconciliation required before applying this index."
    end

    # Composite unique index on carts (user_id, org_id)
    # Note: The existing index_carts_on_user_id is preserved to avoid any risk of breaking
    # external queries, foreign key resolution, or unexpected query planner dependencies.
    add_index :carts, [:user_id, :org_id], unique: true, name: "index_carts_on_user_id_and_org_id"
  end

  def down
    remove_index :carts, name: "index_carts_on_user_id_and_org_id"
  end
end

