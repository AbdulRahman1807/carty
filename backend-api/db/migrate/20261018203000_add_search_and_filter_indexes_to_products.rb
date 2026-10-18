class AddSearchAndFilterIndexesToProducts < ActiveRecord::Migration[8.0]
  def change
    enable_extension "pg_trgm"

    add_index :products, :name, opclass: :gin_trgm_ops, using: :gin, name: "index_products_on_name_trgm"
    add_index :products, :status
    add_index :products, [:status, :created_at]

    add_index :product_variants, [:is_active, :price], name: "index_product_variants_on_is_active_and_price"
    add_index :product_variants, [:is_active, :stock], name: "index_product_variants_on_is_active_and_stock"
  end
end
