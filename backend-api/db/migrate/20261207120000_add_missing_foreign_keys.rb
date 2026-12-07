# frozen_string_literal: true

# Reviews, coupons and coupon redemptions pointed at their parents without a foreign key (only
# reviews -> orders had one). The models already destroy children before their parent, so
# plain restricting keys match what the app does.
#
# A key can't be added over rows whose parent is gone. Rather than fail halfway, the migration
# counts those rows first and stops with the list, so they can be looked at (and fixed or
# removed) before trying again.
class AddMissingForeignKeys < ActiveRecord::Migration[8.0]
  KEYS = [
    [:reviews, :products, :product_id],
    [:reviews, :users, :user_id],
    [:reviews, :organizations, :org_id],
    [:coupon_redemptions, :coupons, :coupon_id],
    [:coupon_redemptions, :orders, :order_id],
    [:coupon_redemptions, :users, :user_id],
    [:coupons, :organizations, :org_id],
  ].freeze

  def up
    orphans = KEYS.filter_map do |table, parent, column|
      count = select_value(<<~SQL.squish).to_i
        SELECT COUNT(*) FROM #{table} child
        WHERE child.#{column} IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM #{parent} WHERE #{parent}.id = child.#{column})
      SQL
      "#{table}.#{column}: #{count} row(s) without a #{parent.to_s.singularize}" if count.positive?
    end
    raise "Can't add foreign keys, these rows have no parent:\n  #{orphans.join("\n  ")}" if orphans.any?

    KEYS.each { |table, parent, column| add_foreign_key table, parent, column: column }
  end

  def down
    KEYS.each { |table, parent, column| remove_foreign_key table, parent, column: column }
  end
end
