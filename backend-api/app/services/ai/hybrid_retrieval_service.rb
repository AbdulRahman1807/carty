# frozen_string_literal: true

require_relative "product_retrieval_service"
require_relative "query_interpreter"

module Ai
  # Production-grade Catalog-Agnostic Hybrid Retrieval Service.
  #
  # Combines:
  # 1. Lexical retrieval (exact SKU, exact title, trigram similarity, category match, token matching)
  # 2. Semantic retrieval (PostgreSQL pgvector cosine distance via ProductRetrievalService)
  # 3. Structured constraints (price ranges, active inventory, category hierarchy)
  # 4. Contextual reference inclusion (products discussed in recent conversation turns)
  # 5. Reciprocal Rank Fusion (RRF) for balanced, robust multi-signal candidate ranking
  class HybridRetrievalService
    DEFAULT_LIMIT = 8
    MAX_LIMIT = 50
    RRF_K = 60.0

    Hit = ProductRetrievalService::Hit
    Result = ProductRetrievalService::Result

    def self.call(**args)
      new(**args).call
    end

    attr_reader :organization, :org_id, :query, :filters, :limit, :max_distance, :provider

    def initialize(
      organization: nil,
      org_id: nil,
      query: nil,
      filters: {},
      limit: DEFAULT_LIMIT,
      max_distance: ProductRetrievalService::DEFAULT_MAX_DISTANCE,
      provider: nil
    )
      @organization = organization
      @org_id = organization&.id || org_id
      @query = query.to_s.strip
      @filters = (filters || {}).with_indifferent_access
      @limit = [[limit.to_i, 1].max, MAX_LIMIT].min
      @max_distance = max_distance
      @provider = provider
    end

    def call
      # 1. Enforce strict store / organization boundary
      if @org_id.blank?
        return Result.new(
          success: false,
          error: "Store/organization context is strictly required for product retrieval",
          error_type: :missing_organization
        )
      end

      # 2. Build structured scope for store and active status
      base_scope = Product.where(org_id: @org_id, status: "active")
      base_scope = apply_price_constraints(base_scope)
      base_scope = apply_stock_constraints(base_scope)
      base_scope = apply_category_constraints(base_scope)

      # 3. Execute Semantic Retrieval (pgvector)
      semantic_hits = []
      if @query.present?
        sem_res = ProductRetrievalService.call(
          organization: @organization,
          org_id: @org_id,
          query: @query,
          filters: @filters,
          limit: [@limit * 2, MAX_LIMIT].min,
          max_distance: @max_distance,
          provider: @provider
        )
        return sem_res unless sem_res.success?

        semantic_hits = sem_res.hits
      end

      # 4. Execute Lexical Retrieval (PostgreSQL pg_trgm, ILIKE, SKU match, category match)
      lexical_hits = fetch_lexical_candidates(@query, base_scope)

      # 5. Fetch Contextual Candidates from recent dialogue references
      context_products = fetch_context_candidates(base_scope)

      # 6. Reciprocal Rank Fusion (RRF) & Relevance Scoring
      scores = Hash.new(0.0)
      candidate_map = {}
      exact_flags = {}

      # Score Lexical candidates
      lexical_hits.each_with_index do |(prod, is_exact, lex_sim), idx|
        candidate_map[prod.id] ||= prod
        rrf = 1.0 / (RRF_K + idx + 1)
        rrf += 1.0 if is_exact
        rrf += (lex_sim * 0.5) if lex_sim.is_a?(Numeric)
        scores[prod.id] += rrf
        exact_flags[prod.id] = true if is_exact
      end

      # Score Semantic candidates
      semantic_hits.each_with_index do |hit, idx|
        prod = hit.product
        candidate_map[prod.id] ||= prod
        rrf = 1.0 / (RRF_K + idx + 1)
        # Add similarity weight
        sim = hit.cosine_similarity || (1.0 - hit.cosine_distance)
        rrf += (sim * 0.5) if sim > 0
        scores[prod.id] += rrf
      end

      # Score Contextual candidates (continuity boost)
      context_products.each do |prod|
        candidate_map[prod.id] ||= prod
        scores[prod.id] += 0.4
      end

      # 7. Out-of-Domain / No-Match Protection:
      # If a candidate has no lexical signal AND no strong semantic signal, discard
      viable_ids = scores.keys.select do |id|
        has_exact = exact_flags[id]
        has_lex = lexical_hits.any? { |(p, _)| p.id == id }
        has_sem = semantic_hits.any? { |h| h.product.id == id && h.cosine_distance <= @max_distance.to_f }
        has_ctx = context_products.any? { |p| p.id == id }

        has_exact || has_lex || has_sem || has_ctx
      end

      # Eager load authoritative associations for serialization and attribute validation
      preloaded = Product.where(id: viable_ids)
                         .includes(:category, :variants, :product_attributes, images_attachments: :blob)
                         .index_by(&:id)

      # 8. Attribute and Product Type Grounding:
      # Discard candidates that conflict with explicit materials or form factors demanded by the user
      grounded_ids = viable_ids.select do |id|
        prod = preloaded[id]
        prod.present? && satisfies_explicit_attributes?(prod, @query)
      end

      # Sort candidates: combined score DESC, tie-break by product ID ASC
      sorted_ids = grounded_ids.sort_by { |id| [-scores[id], id] }
      selected_ids = sorted_ids.slice(0, @limit)

      # Build final Hit objects
      final_hits = selected_ids.map do |id|
        prod = preloaded[id]
        next unless prod

        sem_hit = semantic_hits.find { |h| h.product.id == id }
        dist = if sem_hit
                 sem_hit.cosine_distance
               else
                 # Synthesize distance from rank score
                 norm_score = [scores[id], 1.0].min
                 (1.0 - norm_score).round(4)
               end
        sim = (1.0 - dist).round(4)

        Hit.new(product: prod, cosine_distance: dist, cosine_similarity: sim)
      end.compact

      Result.new(
        success: true,
        products: final_hits.map(&:product),
        hits: final_hits
      )
    end

    private

    STOP_WORDS = %w[
      show find search looking look want need get buy give
      all any every some
      the a an this that these those
      in on at for with of to from by under below above over
      and or but not
      me us you my our your
      do does did can could would should
      is are was were be been
      please tell items products product
    ].to_set.freeze

    MIN_TRIGRAM_SIMILARITY = 0.35

    def fetch_lexical_candidates(raw_text, scope)
      cleaned = raw_text.to_s.strip.downcase
      return [] if cleaned.blank?

      # Extract meaningful tokens (stripping generic search stop words)
      raw_tokens = cleaned.scan(/[a-z0-9]+/i)
      meaningful_tokens = raw_tokens.reject { |t| STOP_WORDS.include?(t) || t.length < 2 }
      meaningful_text = meaningful_tokens.join(" ").presence || cleaned

      candidates = []
      seen_ids = Set.new
      quoted_cleaned = ActiveRecord::Base.connection.quote(cleaned)
      quoted_meaningful = ActiveRecord::Base.connection.quote(meaningful_text)

      # 1. Exact SKU match on active variants (highest priority)
      sku_matches = scope.joins(:variants)
                         .where(product_variants: { is_active: true })
                         .where("LOWER(product_variants.sku) = ? OR LOWER(product_variants.sku) = ?", cleaned, meaningful_text)
                         .distinct
      sku_matches.each do |p|
        if seen_ids.add?(p.id)
          candidates << [p, true, 1.0] # [product, is_exact, similarity]
        end
      end

      # 2. Exact Title match
      exact_titles = scope.where("LOWER(products.name) = ? OR LOWER(products.name) = ?", cleaned, meaningful_text)
      exact_titles.each do |p|
        if seen_ids.add?(p.id)
          candidates << [p, true, 1.0]
        end
      end

      # 3. Category Name match (scoped to tenant)
      sanitized_meaningful = ActiveRecord::Base.sanitize_sql_like(meaningful_text)
      m_like = "%#{sanitized_meaningful}%"

      # If full query or any meaningful token matches an entire category name, include products in that category
      cat_query_terms = ([meaningful_text] + meaningful_tokens).uniq
      cat_query_terms.each do |term|
        next if term.length < 3

        exact_cat_matches = scope.joins(:category)
                                 .where(categories: { org_id: @org_id })
                                 .where("LOWER(categories.name) = ?", term)
                                 .order("products.id ASC")
                                 .limit(10)
        exact_cat_matches.each do |p|
          if seen_ids.add?(p.id)
            candidates << [p, true, 0.95] # Exact category match treated with high confidence
          end
        end
      end

      partial_cat_matches = scope.joins(:category)
                                 .where(categories: { org_id: @org_id })
                                 .where("categories.name ILIKE ? OR similarity(categories.name, #{quoted_meaningful}) >= 0.4", m_like)
                                 .order(Arel.sql("similarity(categories.name, #{quoted_meaningful}) DESC, products.id ASC"))
                                 .limit(10)
      partial_cat_matches.each do |p|
        if seen_ids.add?(p.id)
          candidates << [p, false, 0.75]
        end
      end

      # 4. Product Name match: Substring and Calibrated Trigram Similarity on meaningful text
      name_matches = scope.where(
        "products.name ILIKE ? OR similarity(products.name, #{quoted_meaningful}) >= ?",
        m_like,
        MIN_TRIGRAM_SIMILARITY
      ).order(Arel.sql("similarity(products.name, #{quoted_meaningful}) DESC, products.id ASC"))
       .limit(10)

      name_matches.each do |p|
        if seen_ids.add?(p.id)
          candidates << [p, false, 0.7]
        end
      end

      # 5. Product Description Substring match
      if meaningful_tokens.length == 1 && meaningful_tokens.first.length >= 3
        tok = meaningful_tokens.first
        tok_like = "%#{ActiveRecord::Base.sanitize_sql_like(tok)}%"
        desc_matches = scope.where("products.description ILIKE ?", tok_like).limit(5)
        desc_matches.each do |p|
          if seen_ids.add?(p.id)
            candidates << [p, false, 0.4]
          end
        end
      end

      # 6. Multi-token keyword matching with Quorum Protection (requires >= 50% matching tokens)
      if meaningful_tokens.length >= 2
        # For each product, count how many distinct query tokens appear in its title or description
        scope.includes(:product_attributes).find_each do |p|
          next if seen_ids.include?(p.id)
          next unless satisfies_explicit_attributes?(p, raw_text)

          p_text = "#{p.name} #{p.description}".downcase
          p_words = p_text.scan(/[a-z0-9]+/i)
          matched_count = meaningful_tokens.count { |tok| token_matches_text?(tok, p_text, p_words) }

          # Strict quorum: must match at least 2 tokens and at least 50% of meaningful tokens
          if matched_count >= 2 && matched_count >= (meaningful_tokens.length * 0.5).ceil
            if seen_ids.add?(p.id)
              sim_score = (matched_count.to_f / meaningful_tokens.length).round(2) * 0.6
              candidates << [p, false, sim_score]
            end
          end
        end
      end

      candidates
    end

    def token_matches_text?(tok, text, words)
      return true if text.include?(tok)
      return false if tok.length < 4

      max_dist = tok.length >= 7 ? 2 : 1
      words.any? do |w|
        (w.length - tok.length).abs <= max_dist && levenshtein_distance(tok, w) <= max_dist
      end
    end

    def levenshtein_distance(str1, str2)
      m = str1.length
      n = str2.length
      return m if n.zero?
      return n if m.zero?

      d = Array.new(m + 1) { Array.new(n + 1) }
      (0..m).each { |i| d[i][0] = i }
      (0..n).each { |j| d[0][j] = j }

      (1..n).each do |j|
        (1..m).each do |i|
          cost = (str1[i - 1] == str2[j - 1]) ? 0 : 1
          d[i][j] = [
            d[i - 1][j] + 1,       # deletion
            d[i][j - 1] + 1,       # insertion
            d[i - 1][j - 1] + cost # substitution
          ].min
        end
      end
      d[m][n]
    end

    def fetch_context_candidates(scope)
      ref_ids = Array(@filters[:referenced_product_ids]).map(&:to_i).reject(&:zero?)
      return [] if ref_ids.empty?

      scope.where(id: ref_ids).to_a
    end

    def apply_price_constraints(scope)
      min_price = parse_decimal(filters[:min_price])
      max_price = parse_decimal(filters[:max_price])

      return scope if min_price.nil? && max_price.nil?

      variant_scope = ProductVariant.where(is_active: true)
      variant_scope = variant_scope.where("product_variants.price >= ?", min_price) if min_price
      variant_scope = variant_scope.where("product_variants.price <= ?", max_price) if max_price

      scope.where(id: variant_scope.select(:product_id))
    end

    def apply_stock_constraints(scope)
      raw_stock = filters[:in_stock].nil? ? filters[:in_stock_only] : filters[:in_stock]
      return scope if raw_stock.nil?

      if is_truthy?(raw_stock)
        in_stock_variants = ProductVariant.where(is_active: true).where("product_variants.stock > 0")
        scope.where(id: in_stock_variants.select(:product_id))
      else
        scope
      end
    end

    def apply_category_constraints(scope)
      raw_cat = filters[:category_id] || filters[:category_ids]
      return scope if raw_cat.blank?

      category_ids = parse_ids(raw_cat)
      return scope if category_ids.empty?

      # Strictly scope category hierarchy traversal to active tenant
      child_ids = Category.where(org_id: @org_id, parent_id: category_ids).pluck(:id)
      all_cat_ids = (category_ids + child_ids).uniq

      scope.where(category_id: all_cat_ids)
    end

    def parse_ids(value)
      items = value.is_a?(Array) ? value : value.to_s.split(",")
      items.map { |item| item.to_s.strip.to_i }.reject { |id| id <= 0 }
    end

    def parse_decimal(value)
      return nil if value.blank?

      str = value.to_s.strip
      return nil unless str.match?(/\A\d+(\.\d+)?\z/)

      dec = BigDecimal(str)
      dec >= 0 ? dec : nil
    rescue ArgumentError, TypeError
      nil
    end

    def is_truthy?(value)
      value.to_s.strip.downcase.in?(%w[true 1 yes t])
    end

    KNOWN_MATERIALS = %w[
      leather suede canvas cotton denim wool merino cashmere silk linen velvet
      marble granite quartz teak oak walnut wood steel aluminum brass copper titanium
      nitrile latex silicone ceramic nylon polyester neoprene kevlar
    ].freeze

    def satisfies_explicit_attributes?(product, query_text)
      return true if query_text.blank? || product.nil?

      query_words = query_text.downcase.scan(/[a-z0-9]+/i)

      # 1. Explicit Material Validation:
      # If the query explicitly demands a specific material, the product must support it.
      # Never claim or return a product that cannot establish the requested material.
      requested_materials = KNOWN_MATERIALS.select { |m| query_words.include?(m) }
      if requested_materials.any?
        prod_text = "#{product.name} #{product.description}".downcase
        attr_text = product.product_attributes.map { |a| "#{a.key} #{a.value}" }.join(" ").downcase
        combined = "#{prod_text} #{attr_text}"

        has_requested_material = requested_materials.any? do |m|
          combined.match?(/\b#{Regexp.escape(m)}\b/)
        end
        return false unless has_requested_material
      end

      # 2. Form Factor / Product Type Conflict Detection:
      # e.g., if query explicitly asks for earbuds / in-ear, reject over-ear headphones
      if query_words.any? { |w| %w[earbuds earphone earphones in-ear].include?(w) }
        prod_text = "#{product.name} #{product.description}".downcase
        if prod_text.match?(/\bover-ear\b|\bon-ear\b/) && !prod_text.match?(/\bearbuds?\b|\bin-ear\b/)
          return false
        end
      end

      true
    end
  end
end
