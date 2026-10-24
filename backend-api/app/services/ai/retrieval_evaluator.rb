# frozen_string_literal: true

module Ai
  # Offline repeatable evaluation harness comparing semantic retrieval against lexical search.
  #
  # Computes standard Information Retrieval (IR) metrics:
  # - Recall@K (K=3, K=5)
  # - Precision@K (K=3, K=5)
  # - Mean Reciprocal Rank (MRR)
  # - Normalized Discounted Cumulative Gain (nDCG@K)
  class RetrievalEvaluator
    EvaluationCase = Struct.new(
      :id,
      :category,
      :query_text,
      :expected_product_names,
      :filters,
      :description,
      keyword_init: true
    )

    EvaluationResult = Struct.new(
      :case_id,
      :category,
      :query_text,
      :expected_count,
      :semantic_retrieved_count,
      :lexical_retrieved_count,
      :semantic_metrics,
      :lexical_metrics,
      :semantic_matches,
      :lexical_matches,
      keyword_init: true
    )

    Summary = Struct.new(
      :total_cases,
      :semantic_summary,
      :lexical_summary,
      :detailed_results,
      keyword_init: true
    )

    BENCHMARK_CASES = [
      # 1. Exact Product Name Queries
      EvaluationCase.new(
        id: "exact_01",
        category: "exact_name",
        query_text: "Classic Leather Jacket",
        expected_product_names: ["Classic Leather Jacket"],
        filters: {},
        description: "Exact match for leather jacket title"
      ),
      EvaluationCase.new(
        id: "exact_02",
        category: "exact_name",
        query_text: "Smart Watch Series 5",
        expected_product_names: ["Smart Watch Series 5"],
        filters: {},
        description: "Exact match for smart watch title"
      ),

      # 2. Synonyms and Paraphrases (Vocabulary mismatch)
      EvaluationCase.new(
        id: "synonym_01",
        category: "synonyms_paraphrases",
        query_text: "biker outerwear coat",
        expected_product_names: ["Classic Leather Jacket"],
        filters: {},
        description: "Synonym query for leather jacket without exact word overlap"
      ),
      EvaluationCase.new(
        id: "synonym_02",
        category: "synonyms_paraphrases",
        query_text: "athletic running sneakers",
        expected_product_names: ["Running Shoes"],
        filters: {},
        description: "Paraphrase query for running shoes"
      ),
      EvaluationCase.new(
        id: "synonym_03",
        category: "synonyms_paraphrases",
        query_text: "digital health tracking wristwatch",
        expected_product_names: ["Smart Watch Series 5"],
        filters: {},
        description: "Functional paraphrase for smartwatch"
      ),

      # 3. Attribute-Based Queries
      EvaluationCase.new(
        id: "attr_01",
        category: "attribute_based",
        query_text: "genuine leather clothing",
        expected_product_names: ["Classic Leather Jacket"],
        filters: {},
        description: "Material attribute search"
      ),
      EvaluationCase.new(
        id: "attr_02",
        category: "attribute_based",
        query_text: "lightweight breathable summer cotton",
        expected_product_names: ["Cotton T-Shirt"],
        filters: {},
        description: "Fabric and breathability attributes"
      ),

      # 4. Category Queries
      EvaluationCase.new(
        id: "cat_01",
        category: "category_level",
        query_text: "Clothing and casual apparel",
        expected_product_names: ["Classic Leather Jacket", "Slim Fit Denim Jeans", "Cotton T-Shirt"],
        filters: {},
        description: "Broad category query covering apparel products"
      ),

      # 5. Queries with Price Constraints
      EvaluationCase.new(
        id: "price_01",
        category: "price_constrained",
        query_text: "stylish denim jeans under 60",
        expected_product_names: ["Slim Fit Denim Jeans"],
        filters: { max_price: 60.00 },
        description: "Denim pants with hard max price constraint"
      ),
      EvaluationCase.new(
        id: "price_02",
        category: "price_constrained",
        query_text: "premium jacket over 100",
        expected_product_names: ["Classic Leather Jacket"],
        filters: { min_price: 100.00 },
        description: "High-tier items with hard min price constraint"
      ),

      # 6. Queries Requiring Available Stock
      EvaluationCase.new(
        id: "stock_01",
        category: "stock_constrained",
        query_text: "workout shoes available now",
        expected_product_names: ["Running Shoes"],
        filters: { in_stock: true },
        description: "Requires in-stock inventory on active variants"
      ),

      # 7. Ambiguous and Underspecified Queries
      EvaluationCase.new(
        id: "ambiguous_01",
        category: "ambiguous",
        query_text: "everyday casual comfort",
        expected_product_names: ["Cotton T-Shirt", "Slim Fit Denim Jeans"],
        filters: {},
        description: "Broad thematic intent without specific keywords"
      ),

      # 8. Out-of-Catalog Queries (Expected 0 matches)
      EvaluationCase.new(
        id: "zero_01",
        category: "no_match",
        query_text: "underwater scuba diving submarine gear",
        expected_product_names: [],
        filters: {},
        description: "Completely irrelevant domain query"
      ),
      EvaluationCase.new(
        id: "zero_02",
        category: "no_match",
        query_text: "nuclear rocket propulsion thruster",
        expected_product_names: [],
        filters: {},
        description: "Aerospace technology query with zero catalog overlap"
      )
    ].freeze

    attr_reader :store, :provider

    def initialize(store: nil, provider: nil)
      @store = store || Organization.first
      @provider = provider
    end

    def evaluate
      results = BENCHMARK_CASES.map do |test_case|
        evaluate_case(test_case)
      end

      Summary.new(
        total_cases: results.length,
        semantic_summary: calculate_aggregate_metrics(results.map(&:semantic_metrics)),
        lexical_summary: calculate_aggregate_metrics(results.map(&:lexical_metrics)),
        detailed_results: results
      )
    end

    private

    def evaluate_case(test_case)
      # Find expected product IDs in the current store
      expected_ids = Product.where(org_id: store.id, name: test_case.expected_product_names).pluck(:id)

      # 1. Execute Semantic Retrieval
      semantic_result = ProductRetrievalService.call(
        organization: store,
        query: test_case.query_text,
        filters: test_case.filters,
        limit: 5,
        max_distance: 0.48,
        provider: provider
      )
      semantic_ids = semantic_result.success? ? semantic_result.products.map(&:id) : []

      # 2. Execute Lexical Search Baseline
      lexical_params = test_case.filters.merge(search: test_case.query_text)
      lexical_scope = ProductSearchQuery.new(
        Product.all,
        lexical_params,
        current_store: store
      ).call.limit(5)
      lexical_ids = lexical_scope.pluck(:id)

      EvaluationResult.new(
        case_id: test_case.id,
        category: test_case.category,
        query_text: test_case.query_text,
        expected_count: expected_ids.length,
        semantic_retrieved_count: semantic_ids.length,
        lexical_retrieved_count: lexical_ids.length,
        semantic_metrics: compute_metrics(semantic_ids, expected_ids),
        lexical_metrics: compute_metrics(lexical_ids, expected_ids),
        semantic_matches: Product.where(id: semantic_ids).pluck(:name),
        lexical_matches: Product.where(id: lexical_ids).pluck(:name)
      )
    end

    def compute_metrics(retrieved_ids, expected_ids)
      {
        recall_at_3: recall_at_k(retrieved_ids, expected_ids, 3),
        recall_at_5: recall_at_k(retrieved_ids, expected_ids, 5),
        precision_at_3: precision_at_k(retrieved_ids, expected_ids, 3),
        precision_at_5: precision_at_k(retrieved_ids, expected_ids, 5),
        mrr: reciprocal_rank(retrieved_ids, expected_ids),
        ndcg_at_5: ndcg_at_k(retrieved_ids, expected_ids, 5)
      }
    end

    def recall_at_k(retrieved, expected, k)
      return 1.0 if expected.empty? && retrieved.empty?
      return 0.0 if expected.empty?

      top_k = retrieved.slice(0, k) || []
      hits = (top_k & expected).length
      (hits.to_f / expected.length).round(4)
    end

    def precision_at_k(retrieved, expected, k)
      top_k = retrieved.slice(0, k) || []
      return 1.0 if expected.empty? && top_k.empty?
      return 0.0 if top_k.empty?

      hits = (top_k & expected).length
      (hits.to_f / [top_k.length, k].min).round(4)
    end

    def reciprocal_rank(retrieved, expected)
      return 1.0 if expected.empty? && retrieved.empty?
      return 0.0 if expected.empty?

      retrieved.each_with_index do |id, idx|
        return (1.0 / (idx + 1)).round(4) if expected.include?(id)
      end

      0.0
    end

    def ndcg_at_k(retrieved, expected, k)
      return 1.0 if expected.empty? && retrieved.empty?
      return 0.0 if expected.empty?

      top_k = retrieved.slice(0, k) || []

      dcg = 0.0
      top_k.each_with_index do |id, idx|
        if expected.include?(id)
          dcg += 1.0 / Math.log2(idx + 2) # idx=0 -> log2(2)=1
        end
      end

      idcg = 0.0
      [expected.length, k].min.times do |i|
        idcg += 1.0 / Math.log2(i + 2)
      end

      return 0.0 if idcg.zero?

      (dcg / idcg).round(4)
    end

    def calculate_aggregate_metrics(metrics_list)
      return {} if metrics_list.empty?

      keys = metrics_list.first.keys
      aggregated = {}

      keys.each do |key|
        values = metrics_list.map { |m| m[key] }
        aggregated[key] = (values.sum / values.length.to_f).round(4)
      end

      aggregated
    end
  end
end
