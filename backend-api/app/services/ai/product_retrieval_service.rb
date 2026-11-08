# frozen_string_literal: true

module Ai
  # Deterministic semantic product retrieval service over PostgreSQL pgvector embeddings.
  #
  # Guarantees:
  # - Strict store/organization isolation in SQL before returning any results.
  # - Cosine distance matching utilizing the PostgreSQL HNSW index.
  # - Active catalog filtering (inactive and archived products strictly excluded).
  # - Missing and stale embedding exclusion.
  # - Dynamic price and inventory constraints against current ProductVariant records.
  # - Preloading of catalog associations to prevent N+1 queries during serialization.
  # - Deterministic tie-breaking by product ID.
  # - Clear distinction between empty catalog results and embedding provider errors.
  class ProductRetrievalService
    DEFAULT_LIMIT = 8
    MAX_LIMIT = 50
    DEFAULT_MAX_DISTANCE = 0.48
    MAX_QUERY_LENGTH = 500

    Hit = Struct.new(:product, :cosine_distance, :cosine_similarity, keyword_init: true)

    class Result
      attr_reader :products, :hits, :error, :error_type

      def initialize(success:, products: [], hits: [], error: nil, error_type: nil)
        @success = success
        @products = products
        @hits = hits
        @error = error
        @error_type = error_type
      end

      def success?
        @success
      end

      def empty?
        @products.empty?
      end

      def count
        @products.length
      end
    end

    def self.call(**args)
      new(**args).call
    end

    attr_reader :organization, :org_id, :query, :query_embedding, :filters, :limit, :max_distance, :exclude_stale, :provider

    def initialize(
      organization: nil,
      org_id: nil,
      query: nil,
      query_embedding: nil,
      query_model: nil,
      filters: {},
      limit: DEFAULT_LIMIT,
      max_distance: DEFAULT_MAX_DISTANCE,
      exclude_stale: true,
      provider: nil
    )
      @organization = organization
      @org_id = organization&.id || org_id
      @query = query
      @query_embedding = query_embedding
      @query_model = query_model
      @filters = (filters || {}).with_indifferent_access
      @limit = limit
      @max_distance = max_distance
      @exclude_stale = exclude_stale
      @provider = provider
    end

    def call
      # 1. Enforce explicit store / organization isolation
      if @org_id.blank?
        return Result.new(
          success: false,
          error: "Store/organization context is strictly required for product retrieval",
          error_type: :missing_organization
        )
      end

      # 2. Resolve and validate query vector
      vector_result = resolve_vector
      unless vector_result.success?
        return Result.new(
          success: false,
          error: vector_result.error,
          error_type: vector_result.error_type
        )
      end

      vector = vector_result.vector
      active_prov = @provider || ::Ai::EmbeddingProvider.current
      active_model = @query_model || (active_prov.respond_to?(:model_id) ? active_prov.model_id : nil)

      payload = {
        org_id: @org_id,
        limit: @limit,
        max_distance: @max_distance,
        query_length: @query&.length,
        model_id: active_model
      }

      ActiveSupport::Notifications.instrument("ai.product_retrieval", payload) do
        # 3. Build filtered database query
        scope = build_scope(vector, active_model)

        # 4. Fetch records and post-verify staleness if requested
        records = scope.to_a

        if @exclude_stale
          records = records.reject { |p| p.embedding_stale?(active_model) }
        end

        # 5. Format results with distance and similarity metadata
        hits = records.map do |product|
          raw_dist = product.attributes["cosine_distance"]
          dist = raw_dist ? raw_dist.to_f.round(6) : 0.0
          similarity = (1.0 - dist).round(6)

          Hit.new(
            product: product,
            cosine_distance: dist,
            cosine_similarity: similarity
          )
        end

        payload[:results_count] = hits.length
        payload[:min_distance] = hits.first&.cosine_distance

        Result.new(
          success: true,
          products: hits.map(&:product),
          hits: hits
        )
      end
    end

    private

    VectorResult = Struct.new(:success?, :vector, :error, :error_type)

    def resolve_vector
      if @query_embedding.present?
        validate_embedding(@query_embedding)
      elsif !@query.nil?
        embed_query_text(@query)
      else
        VectorResult.new(false, nil, "Either query text or query_embedding must be provided", :missing_query)
      end
    end

    def validate_embedding(embedding, expected_dim = nil)
      active_dim = expected_dim || (@provider&.dimensions rescue nil) || (defined?(::Ai.configuration) ? ::Ai.configuration.embedding_dimensions : 1536)

      unless embedding.is_a?(Array) && embedding.length == active_dim
        return VectorResult.new(
          false,
          nil,
          "Invalid query embedding dimensions: expected #{active_dim}, got #{embedding&.length}",
          :invalid_embedding
        )
      end

      unless embedding.all? { |v| v.is_a?(Numeric) && v.to_f.finite? }
        return VectorResult.new(
          false,
          nil,
          "Query embedding contains non-numeric or non-finite elements",
          :invalid_embedding
        )
      end

      VectorResult.new(true, embedding.map(&:to_f), nil, nil)
    end

    def embed_query_text(raw_text)
      cleaned = raw_text.to_s.strip
      if cleaned.blank?
        return VectorResult.new(false, nil, "Search query text cannot be blank", :invalid_query)
      end

      truncated = cleaned.slice(0, MAX_QUERY_LENGTH)
      active_provider = @provider || ::Ai::EmbeddingProvider.current

      begin
        vector = active_provider.generate_embedding(truncated)
        validate_embedding(vector, active_provider.respond_to?(:dimensions) ? active_provider.dimensions : nil)
      rescue ::Ai::EmbeddingError => e
        VectorResult.new(false, nil, "Embedding provider failed: #{e.message}", :provider_error)
      rescue StandardError => e
        VectorResult.new(false, nil, "Unexpected error generating embedding: #{e.message}", :provider_error)
      end
    end

    def build_scope(vector, model_id = nil)
      # Store isolation & active status
      scope = Product.where(org_id: @org_id, status: "active")

      # Filter out products without valid embeddings
      scope = scope.where.not(embedding: nil)
                   .where.not(embedded_at: nil)
                   .where.not(embedding_source_hash: nil)

      # Enforce strict embedding model compatibility:
      # Products must be explicitly embedded with the querying provider's model identity.
      # Rows with NULL or mismatched embedding_model are strictly excluded from semantic matching
      # to prevent comparing incompatible vector coordinate spaces.
      if model_id.present?
        scope = scope.where(products: { embedding_model: model_id })
      else
        scope = scope.where.not(products: { embedding_model: nil })
      end

      # Dynamic price constraints against current ProductVariant records
      scope = apply_price_constraints(scope)

      # Dynamic inventory constraints against current ProductVariant records
      scope = apply_stock_constraints(scope)

      # Category constraints
      scope = apply_category_constraints(scope)

      # Vector distance expression using pgvector cosine distance operator <=>
      serialized_vec =
        if vector.is_a?(Array)
          "[#{vector.map(&:to_f).join(',')}]"
        else
          vector.to_s
        end
      quoted_vec = ActiveRecord::Base.connection.quote(serialized_vec)
      distance_sql = "(products.embedding <=> #{quoted_vec}::vector)"

      # Minimum relevance threshold
      if @max_distance.present?
        scope = scope.where("#{distance_sql} <= ?", @max_distance.to_f)
      end

      # Configurable result limit with safe upper bound
      effective_limit = [[@limit.to_i, 1].max, MAX_LIMIT].min

      # Select distance, order by cosine distance ASC with deterministic ID tie-breaker
      scope = scope.select("products.*, #{distance_sql} AS cosine_distance")
                   .order(Arel.sql("#{distance_sql} ASC, products.id ASC"))
                   .limit(effective_limit)

      # Eager load associations to eliminate N+1 queries during serialization
      scope.includes(:category, :variants, :product_attributes, images_attachments: :blob)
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

      # Include subcategories for consistent catalog browsing
      child_ids = Category.where(parent_id: category_ids).pluck(:id)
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
  end
end
