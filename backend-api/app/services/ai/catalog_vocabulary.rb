# frozen_string_literal: true

module Ai
  # The words a store's catalogue uses, which the spell corrector checks shoppers' words against:
  # every distinct word in its active products' names and search terms (ts_stat over
  # to_tsvector('simple', ...)) with the number of products using it. Building that list reads
  # every product, so it is kept in catalog_words, the dictionary table the pg_trgm documentation
  # builds its spelling suggester on, and refreshed in the background (RefreshCatalogWordsJob)
  # instead of on every question.
  #
  # Until a store has been refreshed, readers fall back to reading its products directly
  # (documents_sql), so spelling help never disappears while the table fills.
  module CatalogVocabulary
    module_function

    # The query ts_stat reads: one document per active product of the store.
    def documents_sql(org_id)
      Product.where(org_id: org_id, status: "active")
             .select(Arel.sql("to_tsvector('simple', lower(products.name || ' ' || coalesce(products.search_terms, '')))"))
             .to_sql
    end

    # Whether the store's words have been written.
    def ready?(org_id)
      CatalogWord.exists?(org_id: org_id)
    end

    # Makes the store's rows match its catalogue now: new words added, changed counts updated,
    # words no product uses any more removed. Rows already right are not rewritten. Returns the
    # number of words the store has.
    def refresh(org_id)
      sql = Product.sanitize_sql_array([REFRESH_SQL, { org_id: org_id, documents: documents_sql(org_id) }])
      CatalogWord.transaction do
        CatalogWord.connection.execute(sql) # execute, unlike exec_update, clears the query cache
        CatalogWord.where(org_id: org_id).count
      end
    end

    REFRESH_SQL = <<~SQL.squish
      WITH vocabulary AS (SELECT word, nentry FROM ts_stat(:documents)),
           removed AS (DELETE FROM catalog_words WHERE org_id = :org_id AND word NOT IN (SELECT word FROM vocabulary))
      INSERT INTO catalog_words (org_id, word, nentry)
      SELECT :org_id, word, nentry FROM vocabulary
      ON CONFLICT (org_id, word) DO UPDATE SET nentry = EXCLUDED.nentry
      WHERE catalog_words.nentry <> EXCLUDED.nentry
    SQL
    private_constant :REFRESH_SQL
  end
end
