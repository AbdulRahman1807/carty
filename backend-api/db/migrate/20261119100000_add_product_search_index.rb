# The shopping assistant's search index, kept on each product:
# - search_terms: the category (and parent category), attribute and variant text, refreshed
#   whenever the product, its category, attributes or variants change (Product#refresh_search_terms!);
# - search_vector: a generated full-text vector (English stemming), weighted name > category and
#   attributes > description, with a GIN index;
# - a trigram GIN index over name + search_terms for typo-tolerant matching (pg_trgm), and
#   fuzzystrmatch for the edit distance the spelling corrector ranks suggestions by;
# - embedding becomes vector(384) for the local multilingual-e5-small model. Vectors from the old
#   1536-dimension setup can't be converted, so they are cleared and regenerated
#   (bin/rails ai:embeddings:backfill ALL=true).
class AddProductSearchIndex < ActiveRecord::Migration[8.0]
  SEARCH_VECTOR = <<~SQL.squish
    setweight(to_tsvector('english', coalesce(name, '')), 'A') ||
    setweight(to_tsvector('english', coalesce(search_terms, '')), 'B') ||
    setweight(to_tsvector('english', coalesce(description, '')), 'C')
  SQL

  def up
    enable_extension "fuzzystrmatch"
    change_table :products, bulk: true do |t|
      t.text :search_terms
      t.virtual :search_vector, type: :tsvector, as: SEARCH_VECTOR, stored: true
    end
    add_index :products, :search_vector, using: :gin
    execute <<~SQL.squish
      CREATE INDEX index_products_on_search_text_trgm ON products
      USING gin ((lower(name || ' ' || coalesce(search_terms, ''))) gin_trgm_ops)
    SQL

    execute <<~SQL.squish
      UPDATE products p SET search_terms = nullif(concat_ws(' ',
        c.name, parent.name,
        (SELECT string_agg(a.key || ' ' || a.value, ' ' ORDER BY a.id) FROM product_attributes a WHERE a.product_id = p.id),
        (SELECT string_agg(v.name, ' ' ORDER BY v.id) FROM product_variants v
          WHERE v.product_id = p.id AND v.is_active AND lower(v.name) NOT IN ('default', 'standard'))
      ), '')
      FROM categories c LEFT JOIN categories parent ON parent.id = c.parent_id
      WHERE c.id = p.category_id
    SQL

    remove_index :products, name: "index_products_on_embedding_cosine"
    execute "UPDATE products SET embedding = NULL, embedded_at = NULL, embedding_source_hash = NULL, embedding_model = NULL"
    change_column :products, :embedding, :vector, limit: 384
    add_index :products, :embedding, using: :hnsw, opclass: :vector_cosine_ops, name: "index_products_on_embedding_cosine"
  end

  def down
    remove_index :products, name: "index_products_on_embedding_cosine"
    execute "UPDATE products SET embedding = NULL, embedded_at = NULL, embedding_source_hash = NULL, embedding_model = NULL"
    change_column :products, :embedding, :vector, limit: 1536
    add_index :products, :embedding, using: :hnsw, opclass: :vector_cosine_ops, name: "index_products_on_embedding_cosine"

    execute "DROP INDEX index_products_on_search_text_trgm"
    remove_index :products, :search_vector
    change_table :products, bulk: true do |t|
      t.remove :search_vector, :search_terms
    end
    disable_extension "fuzzystrmatch"
  end
end
