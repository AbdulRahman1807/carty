# Each category's product count, kept by Rails as products are added, moved and deleted (a counter
# cache), so listing categories, or products with their category, reads no count per row.
class AddProductsCountToCategories < ActiveRecord::Migration[8.1]
  def up
    add_column :categories, :products_count, :integer, null: false, default: 0

    execute <<~SQL.squish
      UPDATE categories SET products_count = counts.total
      FROM (SELECT category_id, COUNT(*) AS total FROM products WHERE category_id IS NOT NULL GROUP BY category_id) AS counts
      WHERE categories.id = counts.category_id
    SQL
  end

  def down
    remove_column :categories, :products_count
  end
end
