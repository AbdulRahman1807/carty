# frozen_string_literal: true

# Every distinct word in a store's active products' names and search terms, with the number of
# products it appears in. The shopping assistant's spell corrector looks a misspelt word up here
# (trigram index, then edit distance) instead of rebuilding this list from the whole catalogue on
# every question. Refreshed in the background by RefreshCatalogWordsJob; until a store's first
# refresh the corrector reads the products directly.
class CreateCatalogWords < ActiveRecord::Migration[8.0]
  def change
    create_table :catalog_words do |t| # rubocop:disable Rails/CreateTableWithTimestamps -- rewritten wholesale by the refresh; a timestamp says nothing
      t.bigint :org_id, null: false
      t.text :word, null: false
      t.integer :nentry, null: false
    end
    add_index :catalog_words, [:org_id, :word], unique: true
    add_index :catalog_words, :word, using: :gin, opclass: :gin_trgm_ops
    add_foreign_key :catalog_words, :organizations, column: :org_id, on_delete: :cascade
  end
end
