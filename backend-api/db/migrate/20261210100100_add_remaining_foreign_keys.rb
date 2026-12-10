# frozen_string_literal: true

# The belongs_to associations that 20261207120000_add_missing_foreign_keys left without a key.
# An order keeps its record when its coupon is deleted (Coupon has_many :orders,
# dependent: :nullify), so that key nullifies. The rest restrict: categories with subcategories
# or coupons can't be deleted, and users are anonymised, never deleted.
#
# As in that migration, rows whose parent is gone are counted first and listed, rather than
# failing halfway.
class AddRemainingForeignKeys < ActiveRecord::Migration[8.0]
  KEYS = [
    [:orders, :coupons, :coupon_id, { on_delete: :nullify }],
    [:coupons, :categories, :category_id, {}],
    [:categories, :categories, :parent_id, {}],
    [:reviews, :users, :moderated_by_id, {}],
    [:reconciliation_anomaly_resolutions, :users, :admin_user_id, {}],
  ].freeze

  def up
    orphans = KEYS.filter_map do |table, parent, column, _options|
      count = select_value(<<~SQL.squish).to_i
        SELECT COUNT(*) FROM #{table} child
        WHERE child.#{column} IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM #{parent} WHERE #{parent}.id = child.#{column})
      SQL
      "#{table}.#{column}: #{count} row(s) without a #{parent.to_s.singularize}" if count.positive?
    end
    raise "Can't add foreign keys, these rows have no parent:\n  #{orphans.join("\n  ")}" if orphans.any?

    KEYS.each { |table, parent, column, options| add_foreign_key table, parent, column: column, **options }
  end

  def down
    KEYS.each { |table, parent, column, _options| remove_foreign_key table, parent, column: column }
  end
end
