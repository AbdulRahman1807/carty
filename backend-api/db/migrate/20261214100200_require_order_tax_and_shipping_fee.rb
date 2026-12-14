# An order's tax and shipping fee could be empty, which every reader took as zero, and which let a
# locked order's zero be replaced by nothing. The database now requires them.
#
# Orders are in use while this runs, so the rule is added unchecked, validated without blocking
# writes, and only then made NOT NULL, which the validated constraint lets PostgreSQL do at once.
class RequireOrderTaxAndShippingFee < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  COLUMNS = %i[tax shipping_fee].freeze

  def up
    COLUMNS.each do |column|
      constraint = "orders_#{column}_not_null"
      add_check_constraint :orders, "#{column} IS NOT NULL", name: constraint, validate: false, if_not_exists: true
      execute "UPDATE orders SET #{column} = 0 WHERE #{column} IS NULL"
      validate_check_constraint :orders, name: constraint
      change_column_null :orders, column, false
      remove_check_constraint :orders, name: constraint
    end
  end

  def down
    COLUMNS.each { |column| change_column_null :orders, column, true }
  end
end
