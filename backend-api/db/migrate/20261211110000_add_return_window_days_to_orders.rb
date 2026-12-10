# The return window the store offered when the order was placed (Order#return_window). Orders
# placed before this column keep following the store's current setting (null).
class AddReturnWindowDaysToOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :return_window_days, :integer
  end
end
