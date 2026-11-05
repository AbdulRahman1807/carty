# db/migrate/20261101180000_create_cart_migrations.rb
# frozen_string_literal: true

class CreateCartMigrations < ActiveRecord::Migration[8.0]
  def change
    create_table :cart_migrations do |t|
      t.references :cart, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.bigint :org_id, null: false
      t.string :migration_id, null: false
      t.string :status, null: false, default: "completed"
      t.jsonb :source_items, default: []
      t.jsonb :merged_items, default: []
      t.jsonb :rejected_items, default: []

      t.timestamps
    end

    add_foreign_key :cart_migrations, :organizations, column: :org_id
    add_index :cart_migrations, :org_id
    add_index :cart_migrations, :migration_id, unique: true
    add_index :cart_migrations, [:cart_id, :created_at]
    add_index :cart_migrations, [:user_id, :created_at]
  end
end

