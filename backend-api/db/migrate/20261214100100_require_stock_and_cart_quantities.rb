# Stock and cart quantities were nullable, though a missing one means nothing and arithmetic on it
# fails. The database now requires them.
class RequireStockAndCartQuantities < ActiveRecord::Migration[8.1]
  def change
    change_column_null :product_variants, :stock, false, 0
    change_column_null :cart_items, :quantity, false, 1
    reversible do |direction|
      direction.up { execute "UPDATE cart_items SET total = price * quantity WHERE total IS NULL" }
    end
    change_column_null :cart_items, :total, false
  end
end
