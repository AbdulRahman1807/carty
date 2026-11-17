# Collections group products for the storefront ("Summer sale", "Bestsellers"): hand-picked
# (collection_products, in the team's order) or automatic (rules evaluated by CollectionProducts).
class CreateCollections < ActiveRecord::Migration[8.0]
  def change
    create_table :collections do |t|
      t.bigint :org_id, null: false
      t.string :name, null: false
      t.string :slug, null: false
      t.text :description
      t.string :kind, null: false, default: "manual"
      t.jsonb :rules, null: false, default: {}
      t.string :sort_order, null: false, default: "manual"
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_foreign_key :collections, :organizations, column: :org_id
    add_index :collections, [:org_id, :slug], unique: true
    add_check_constraint :collections, "kind IN ('manual', 'automatic')", name: "collections_kind_check"

    create_table :collection_products do |t|
      t.references :collection, null: false, foreign_key: { on_delete: :cascade }
      t.references :product, null: false, foreign_key: { on_delete: :cascade }
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :collection_products, [:collection_id, :product_id], unique: true
    add_index :collection_products, [:collection_id, :position]
  end
end
