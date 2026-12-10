# frozen_string_literal: true

# These columns have defaults but still allowed NULL. NULLs are counted first and listed,
# so they can be looked at before trying again, instead of being overwritten here.
class RequireOrderTotalsAndStatus < ActiveRecord::Migration[8.0]
  COLUMNS = [
    [:orders, :status],
    [:orders, :payment_status],
    [:orders, :subtotal],
    [:orders, :total],
    [:order_items, :quantity],
  ].freeze

  def up
    nulls = COLUMNS.filter_map do |table, column|
      count = select_value("SELECT COUNT(*) FROM #{table} WHERE #{column} IS NULL").to_i
      "#{table}.#{column}: #{count} row(s)" if count.positive?
    end
    raise "Can't make these columns required, they have NULLs:\n  #{nulls.join("\n  ")}" if nulls.any?

    COLUMNS.each { |table, column| change_column_null table, column, false }
  end

  def down
    COLUMNS.each { |table, column| change_column_null table, column, true }
  end
end
