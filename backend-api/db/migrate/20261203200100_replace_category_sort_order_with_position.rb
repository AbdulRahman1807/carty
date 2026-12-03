# Categories are put in order by dragging them in the admin, not by typing a number. Each
# category's position counts from 0 among its siblings (the categories with the same parent).
# The order shown today (sort_order, then name) becomes the starting order.
class ReplaceCategorySortOrderWithPosition < ActiveRecord::Migration[8.0]
  def up
    rename_column :categories, :sort_order, :position

    execute <<~SQL.squish
      UPDATE categories SET position = ranked.row - 1
      FROM (
        SELECT id, ROW_NUMBER() OVER (PARTITION BY org_id, parent_id ORDER BY position NULLS LAST, name, id) AS row
        FROM categories
      ) ranked
      WHERE categories.id = ranked.id
    SQL

    change_column_null :categories, :position, false
    add_index :categories, [:org_id, :parent_id, :position]
  end

  def down
    remove_index :categories, [:org_id, :parent_id, :position]
    change_column_null :categories, :position, true
    rename_column :categories, :position, :sort_order
  end
end
