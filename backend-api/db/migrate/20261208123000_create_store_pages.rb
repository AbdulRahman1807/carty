# frozen_string_literal: true

# The store's own About and FAQ pages, written by the team in Admin › Online store. One row per page:
# About keeps its text in body, FAQ keeps its questions and answers in entries.
class CreateStorePages < ActiveRecord::Migration[8.0]
  def change
    create_table :store_pages do |t|
      t.bigint :org_id, null: false
      t.string :slug, null: false
      t.text :body
      t.jsonb :entries, null: false, default: []
      t.timestamps
    end
    add_index :store_pages, [:org_id, :slug], unique: true
    add_foreign_key :store_pages, :organizations, column: :org_id
  end
end
