# frozen_string_literal: true

class AddEmbeddingMetadataToProducts < ActiveRecord::Migration[8.0]
  def up
    enable_extension "vector" unless extension_enabled?("vector")

    change_table :products do |t|
      t.vector :embedding, limit: 1536
      t.string :embedding_source_hash
      t.datetime :embedded_at
    end

    add_index :products, :embedding, using: :hnsw, opclass: :vector_cosine_ops, name: "index_products_on_embedding_cosine"
  end

  def down
    remove_index :products, name: "index_products_on_embedding_cosine" if index_exists?(:products, :embedding, name: "index_products_on_embedding_cosine")
    remove_column :products, :embedding, :vector, limit: 1536 if column_exists?(:products, :embedding)
    remove_column :products, :embedding_source_hash, :string if column_exists?(:products, :embedding_source_hash)
    remove_column :products, :embedded_at, :datetime if column_exists?(:products, :embedded_at)
  end
end
