# The store's own product fields ("Blade steel", "Size"), the categories that offer them, and a
# link from each specification that holds one of their values. A specification without a field
# stays as it was.
class CreateProductFields < ActiveRecord::Migration[8.1]
  def change
    create_product_fields
    create_category_product_fields

    add_reference :product_attributes, :product_field, foreign_key: { on_delete: :nullify }
    add_index :product_attributes, [:product_id, :product_field_id], unique: true, where: "product_field_id IS NOT NULL"
  end

  private

  def create_product_fields
    create_table :product_fields do |t|
      t.bigint :org_id, null: false
      t.string :key, null: false
      t.string :label, null: false
      t.string :kind, null: false
      t.string :choices, array: true, default: [], null: false
      t.string :unit
      t.boolean :filterable, default: false, null: false
      t.boolean :all_products, default: false, null: false
      t.integer :position, default: 0, null: false
      t.timestamps

      t.index [:org_id, :key], unique: true
      t.index "org_id, lower((label)::text)", unique: true, name: "index_product_fields_on_org_id_and_lower_label"
    end
    add_foreign_key :product_fields, :organizations, column: :org_id
  end

  def create_category_product_fields
    create_table :category_product_fields do |t|
      t.references :category, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :product_field, null: false, foreign_key: { on_delete: :cascade }
      t.integer :position, default: 0, null: false
      t.timestamps

      t.index [:category_id, :product_field_id], unique: true
    end
  end
end
