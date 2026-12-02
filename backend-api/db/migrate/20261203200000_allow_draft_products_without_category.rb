# frozen_string_literal: true

# A draft product (status "draft") can be saved before its category is chosen; every other
# status still requires one (Product validates it).
class AllowDraftProductsWithoutCategory < ActiveRecord::Migration[8.0]
  def change
    change_column_null :products, :category_id, true
  end
end
