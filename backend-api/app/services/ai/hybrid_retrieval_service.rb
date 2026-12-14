# frozen_string_literal: true

require_relative "product_retrieval_service"
require_relative "catalog_spell_corrector"

module Ai
  # Finds the store's products for a shopper's query: the hybrid search used by e-commerce
  # search engines and RAG assistants, built on PostgreSQL.
  #
  # Retrievers, each producing its own ranking:
  # - SKU: a query that is exactly a variant's SKU puts that product first.
  # - Keyword: full-text search over products.search_vector (English stemming), ranked by
  #   ts_rank_cd with the name weighted above category, attributes and variants, and those
  #   above the description. A product must match enough of the query's terms, by
  #   Elasticsearch's minimum_should_match "2<75%": every term of a one- or two-term query,
  #   75% (rounded down) of a longer one. So "lether jaket" doesn't bring back a canvas jacket,
  #   and one incidental word ("high" in "high-speed centrifuge") isn't enough. A misspelt term
  #   also matches the catalogue spelling it most likely meant (CatalogSpellCorrector).
  # - Fuzzy: pg_trgm word similarity over the name and search terms, for partial and run-together
  #   words ("headphone", "tshirt") the keyword retriever can't see.
  # - Semantic: nearest neighbours by embedding (ProductRetrievalService), for synonyms,
  #   descriptions and other languages ("trainers for jogging", "shaadi ke liye kurta"). It
  #   embeds the query as typed: the model copes with typos itself, and spelling correction,
  #   which can guess wrong (most of all on Hinglish), stays a keyword-search aid. Independent
  #   retrievers are also what makes rank fusion work.
  # - Collection: the products of an active collection the query names ("summer edit"), read
  #   when asked so hand-picked and rule-based collections are always current. A collection
  #   matches when the query holds every word of its name or every word of the query is in the name.
  # - Conversation: products the shopper is talking about ("is the second one in stock?").
  # - Browse: a request with nothing to search for ("what do you sell?") gets the store's
  #   best-rated in-stock products, so a broad question is answered with the catalogue rather
  #   than with "nothing found".
  #
  # The rankings are merged with Reciprocal Rank Fusion (Cormack, Clarke & Büttcher, 2009):
  # score = sum over retrievers of 1 / (k + rank), k = 60. RRF needs no score calibration
  # between retrievers, and a product found by several of them rises to the top.
  #
  # Relevance: keyword, fuzzy, SKU and conversation matches are relevant by construction; a
  # product found only by the semantic retriever must be within the embedding model's
  # calibrated distance (EmbeddingProvider#max_relevant_distance), so a query for something the
  # store doesn't sell returns nothing rather than the least-unrelated products.
  #
  # If the embedding model fails, the keyword retrievers answer alone and the failure is logged.
  # Store, active status, price, stock and category filters apply to every retriever.
  class HybridRetrievalService
    DEFAULT_LIMIT = 8
    MAX_LIMIT = 50
    RRF_K = 60
    CANDIDATES_PER_RETRIEVER = 50
    BROWSE_CANDIDATES = 10
    MAX_COLLECTIONS = 3
    # minimum_should_match "2<75%"
    ALL_TERMS_REQUIRED_UP_TO = 2
    MINIMUM_SHOULD_MATCH = 0.75
    MAX_QUERY_LENGTH = ProductRetrievalService::MAX_QUERY_LENGTH

    # matched_by: the retrievers that found the product (:sku, :keyword, :fuzzy, :semantic,
    # :collection, :conversation, :browse). cosine_distance: the semantic distance, when the semantic retriever
    # found it.
    Hit = Struct.new(:product, :score, :matched_by, :cosine_distance, keyword_init: true)
    Result = ProductRetrievalService::Result

    def self.call(**args)
      new(**args).call
    end

    attr_reader :org_id, :query, :filters, :limit

    def initialize(organization: nil, org_id: nil, query: nil, filters: {}, limit: DEFAULT_LIMIT, max_distance: nil, provider: nil, retrievers: nil)
      @organization = organization
      @org_id = organization&.id || org_id
      @query = query.to_s.strip.slice(0, MAX_QUERY_LENGTH)
      @filters = (filters || {}).with_indifferent_access
      @limit = limit.to_i.clamp(1, MAX_LIMIT)
      @max_distance = max_distance
      @provider = provider
      @retrievers = retrievers&.map(&:to_sym) # nil: all of them; the benchmark runs them one at a time
    end

    def call
      if @org_id.blank?
        return Result.new(success: false, error: "Store/organization context is strictly required for product retrieval",
                          error_type: :missing_organization)
      end

      rankings = {}
      distances = {}
      if @query.present?
        spelling = CatalogSpellCorrector.call(org_id: @org_id, text: @query)
        rankings[:sku] = sku_matches if use?(:sku)
        rankings[:keyword] = keyword_matches(spelling) if use?(:keyword)
        rankings[:fuzzy] = fuzzy_matches(spelling.text) if use?(:fuzzy)
        rankings[:collection] = collection_matches if use?(:collection)
        if use?(:semantic)
          distances = semantic_matches(@query)
          rankings[:semantic] = distances.keys
        end
      end
      rankings[:conversation] = conversation_matches if use?(:conversation)
      rankings[:browse] = browse_matches if use?(:browse) && @query.blank? && rankings.fetch(:conversation, []).empty?

      hits = fuse(rankings, distances)
      Result.new(success: true, products: hits.map(&:product), hits: hits)
    end

    private

    def use?(retriever)
      @retrievers.nil? || @retrievers.include?(retriever)
    end

    # The store's active products that pass the shopper's filters.
    def scope
      @scope ||= ProductFilters.apply(Product.where(org_id: @org_id, status: "active"), @filters, org_id: @org_id)
    end

    def sku_matches
      scope.joins(:variants)
           .where(product_variants: { is_active: true })
           .where("lower(product_variants.sku) = ?", @query.downcase)
           .distinct.pluck(:id)
    end

    # Full-text search: products matching enough of the query's terms, best ranked first.
    def keyword_matches(spelling)
      terms = query_terms(spelling)
      return [] if terms.empty?

      required = terms.size <= ALL_TERMS_REQUIRED_UP_TO ? terms.size : (terms.size * MINIMUM_SHOULD_MATCH).floor
      any_term = terms.map { |term| "(#{term})" }.join(" | ")
      rank = Product.sanitize_sql_array(["ts_rank_cd(products.search_vector, ?::tsquery) DESC, products.id ASC", any_term])
      scope.where(<<~SQL.squish, terms: terms, required: required)
        (SELECT count(*) FROM unnest(ARRAY[:terms]::tsquery[]) AS term WHERE products.search_vector @@ term) >= :required
      SQL
           .order(Arel.sql(rank))
           .limit(CANDIDATES_PER_RETRIEVER)
           .pluck(:id)
    end

    # One tsquery (as text) per distinct query term, stemmed and without stop words: "jeens"
    # becomes 'jeen' | 'jean', and "shirt" and "shirts" are one term.
    def query_terms(spelling)
      words = @query.downcase.scan(/[[:alnum:]]+/).uniq
      return [] if words.empty?

      texts = words.map { |word| [word, spelling.corrections[word]].compact.join(" or ") }
      sql = Product.sanitize_sql_array([<<~SQL.squish, texts])
        SELECT DISTINCT q::text FROM unnest(ARRAY[?]::text[]) AS t(text),
          LATERAL websearch_to_tsquery('english', t.text) AS q
        WHERE numnode(q) > 0
      SQL
      connection.select_values(sql)
    end

    # pg_trgm's <% operator: the query's trigrams appear in some stretch of the name and search
    # terms (word_similarity at least pg_trgm.word_similarity_threshold, 0.6 by default), served
    # by index_products_on_search_text_trgm.
    def fuzzy_matches(text)
      text = text.downcase
      similarity = Product.sanitize_sql_array(["word_similarity(?, #{SEARCH_TEXT_SQL}) DESC, products.id ASC", text])
      scope.where("? <% #{SEARCH_TEXT_SQL}", text)
           .order(Arel.sql(similarity))
           .limit(CANDIDATES_PER_RETRIEVER)
           .pluck(:id)
    end
    SEARCH_TEXT_SQL = "lower(products.name || ' ' || coalesce(products.search_terms, ''))"
    private_constant :SEARCH_TEXT_SQL

    # { product id => cosine distance }, nearest first, within the model's relevance cut-off.
    # Empty when the embedding model is unavailable: keyword search still answers.
    def semantic_matches(text)
      result = ProductRetrievalService.call(org_id: @org_id, query: text, filters: @filters,
                                            limit: CANDIDATES_PER_RETRIEVER, max_distance: @max_distance, provider: @provider)
      unless result.success?
        Rails.logger.warn("[HybridRetrievalService] Semantic search unavailable, using keyword search only: #{result.error}")
        return {}
      end

      result.hits.to_h { |hit| [hit.product.id, hit.cosine_distance] }
    end

    # The products of the active collections the query names, in each collection's own order.
    def collection_matches
      collections = Collection.active.where(org_id: @org_id)
                              .where("to_tsvector('english', :query) @@ plainto_tsquery('english', collections.name) " \
                                     "OR to_tsvector('english', collections.name) @@ plainto_tsquery('english', :query)",
                                     query: @query)
                              .order(:id).limit(MAX_COLLECTIONS)
      # Filtered before the limit, so a large collection's later products can still match.
      allowed = scope.reselect("products.id").reorder(nil)
      collections.flat_map do |collection|
        collection.products_scope.where(products: { id: allowed }).limit(CANDIDATES_PER_RETRIEVER).pluck("products.id")
      end.uniq
    end

    # The store's in-stock products, best rated first, newest among equals.
    def browse_matches
      in_stock = ProductVariant.where(is_active: true).where("product_variants.stock > 0").select(:product_id)
      scope.where(id: in_stock)
           .order(average_rating: :desc, reviews_count: :desc, created_at: :desc, id: :asc)
           .limit(BROWSE_CANDIDATES)
           .pluck(:id)
    end

    # Products the shopper is already talking about stay in the results whatever the message
    # filters by: "is it in stock?" is about a product that may be sold out, and "is it under
    # 500?" about one that may cost more. The model answers from the variants' price and stock.
    def conversation_matches
      ids = Array(@filters[:referenced_product_ids]).map(&:to_i).select(&:positive?)
      return [] if ids.empty?

      found = Product.where(org_id: @org_id, status: "active", id: ids).pluck(:id).to_set
      ids.select { |id| found.include?(id) }.uniq
    end

    # Reciprocal Rank Fusion; an exact SKU match always comes first.
    def fuse(rankings, distances)
      scores = Hash.new(0.0)
      matched_by = Hash.new { |hash, id| hash[id] = [] }
      rankings.each do |retriever, ids|
        ids.each_with_index do |id, index|
          scores[id] += 1.0 / (RRF_K + index + 1)
          matched_by[id] << retriever
        end
      end

      sku = rankings.fetch(:sku, []).to_set
      ranked_ids = scores.keys.sort_by { |id| [sku.include?(id) ? 0 : 1, -scores[id], id] }.first(@limit)
      products = Product.where(id: ranked_ids)
                        .includes(:category, :variants, :product_attributes, images_attachments: :blob)
                        .index_by(&:id)

      ranked_ids.filter_map do |id|
        next unless products[id]

        Hit.new(product: products[id], score: scores[id].round(6), matched_by: matched_by[id], cosine_distance: distances[id])
      end
    end

    def connection
      Product.connection
    end
  end
end
