# What the team puts on the storefront: scheduled hero banners, the announcement bar above the
# header, and the ordered homepage sections. All belong to the store and are edited by owners
# and staff (Admin › Online store).
class CreateStorefrontContent < ActiveRecord::Migration[8.0]
  def change
    create_table :banners do |t|
      t.bigint :org_id, null: false
      t.string :title, null: false
      t.string :subtitle
      t.string :button_label
      t.string :link_url
      t.integer :position, null: false, default: 0
      t.datetime :starts_at
      t.datetime :ends_at
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_foreign_key :banners, :organizations, column: :org_id
    add_index :banners, [:org_id, :position]

    create_table :announcements do |t|
      t.bigint :org_id, null: false
      t.string :message, null: false
      t.string :link_label
      t.string :link_url
      t.datetime :starts_at
      t.datetime :ends_at
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_foreign_key :announcements, :organizations, column: :org_id
    add_index :announcements, [:org_id, :starts_at]

    create_table :homepage_sections do |t|
      t.bigint :org_id, null: false
      t.string :kind, null: false
      t.string :title
      t.string :subtitle
      t.jsonb :settings, null: false, default: {}
      t.integer :position, null: false, default: 0
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_foreign_key :homepage_sections, :organizations, column: :org_id
    add_index :homepage_sections, [:org_id, :position]
  end
end
