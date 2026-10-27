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
      :is_no_match,
      :classification,
      :semantic_retrieved_count,
      :lexical_retrieved_count,
      :hybrid_retrieved_count,
      :semantic_metrics,
      :lexical_metrics,
      :hybrid_metrics,
      :semantic_matches,
      :lexical_matches,
      :hybrid_matches,
      keyword_init: true
    )

    ClassificationSummary = Struct.new(
      :total_cases,
      :in_catalog_cases,
      :no_match_cases,
      :tp,
      :fn,
      :tn,
      :fp,
      :successful_rejection_rate,
      :out_of_catalog_fp_rate,
      :in_catalog_hit_rate,
      keyword_init: true
    )

    Summary = Struct.new(
      :total_cases,
      :in_catalog_cases,
      :no_match_cases,
      :macro_averages,
      :micro_averages,
      :classification_summary,
      :semantic_summary,
      :lexical_summary,
      :hybrid_summary,
      :category_breakdown,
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
        expected_product_names: ["Prod 1", "Classic Leather Jacket", "Slim Fit Denim Jeans", "Cotton T-Shirt"],
        filters: {},
        description: "Broad category query covering apparel products"
      ),
      EvaluationCase.new(
        id: "cat_02",
        category: "category_level",
        query_text: "show all clothing",
        expected_product_names: ["Prod 1"],
        filters: {},
        description: "Direct category query for store clothing department"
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

      in_catalog_results = results.reject(&:is_no_match)
      no_match_results = results.select(&:is_no_match)

      hybrid_classification = calculate_classification_summary(results, method: :hybrid_metrics)
      hybrid_micro = calculate_ranking_micro_averages(results, method: :hybrid_metrics)
      hybrid_macro = calculate_ranking_macro_averages(results, method: :hybrid_metrics)

      semantic_micro = calculate_ranking_micro_averages(results, method: :semantic_metrics)
      lexical_micro = calculate_ranking_micro_averages(results, method: :lexical_metrics)

      # Build category breakdown
      category_breakdown = results.group_by(&:category).transform_values do |cat_results|
        {
          total: cat_results.length,
          in_catalog: cat_results.count { |r| !r.is_no_match },
          no_match: cat_results.count(&:is_no_match),
          ranking_micro: calculate_ranking_micro_averages(cat_results, method: :hybrid_metrics),
          classification: calculate_classification_summary(cat_results, method: :hybrid_metrics)
        }
      end

      # For backward compatibility, hybrid_summary merges ranking micro metrics with classification
      compat_hybrid_summary = hybrid_micro.merge(
        tp: hybrid_classification.tp,
        fn: hybrid_classification.fn,
        tn: hybrid_classification.tn,
        fp: hybrid_classification.fp,
        successful_rejection_rate: hybrid_classification.successful_rejection_rate,
        out_of_catalog_fp_rate: hybrid_classification.out_of_catalog_fp_rate,
        in_catalog_hit_rate: hybrid_classification.in_catalog_hit_rate
      )

      Summary.new(
        total_cases: results.length,
        in_catalog_cases: in_catalog_results.length,
        no_match_cases: no_match_results.length,
        macro_averages: hybrid_macro,
        micro_averages: hybrid_micro,
        classification_summary: hybrid_classification,
        semantic_summary: semantic_micro,
        lexical_summary: lexical_micro,
        hybrid_summary: compat_hybrid_summary,
        category_breakdown: category_breakdown,
        detailed_results: results
      )
    end

    private

    def evaluate_case(test_case)
      is_no_match = test_case.expected_product_names.empty?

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

      # 3. Execute Production Hybrid Retrieval (RRF Fused)
      hybrid_result = HybridRetrievalService.call(
        organization: store,
        query: test_case.query_text,
        filters: test_case.filters,
        limit: 5,
        provider: provider
      )
      hybrid_ids = hybrid_result.success? ? hybrid_result.products.map(&:id) : []

      all_ids = (semantic_ids + lexical_ids + hybrid_ids).uniq
      records_by_id = Product.where(id: all_ids).index_by(&:id)

      hybrid_classification = classify_query(hybrid_ids, expected_ids, is_no_match: is_no_match)

      EvaluationResult.new(
        case_id: test_case.id,
        category: test_case.category,
        query_text: test_case.query_text,
        expected_count: test_case.expected_product_names.length,
        is_no_match: is_no_match,
        classification: hybrid_classification,
        semantic_retrieved_count: semantic_ids.length,
        lexical_retrieved_count: lexical_ids.length,
        hybrid_retrieved_count: hybrid_ids.length,
        semantic_metrics: compute_metrics(semantic_ids, expected_ids, is_no_match: is_no_match),
        lexical_metrics: compute_metrics(lexical_ids, expected_ids, is_no_match: is_no_match),
        hybrid_metrics: compute_metrics(hybrid_ids, expected_ids, is_no_match: is_no_match),
        semantic_matches: semantic_ids.map { |id| records_by_id[id]&.name }.compact,
        lexical_matches: lexical_ids.map { |id| records_by_id[id]&.name }.compact,
        hybrid_matches: hybrid_ids.map { |id| records_by_id[id]&.name }.compact
      )
    end

    def compute_metrics(retrieved_ids, expected_ids, is_no_match: false)
      classification = classify_query(retrieved_ids, expected_ids, is_no_match: is_no_match)

      if is_no_match
        return {
          is_no_match: true,
          classification: classification,
          recall_at_3: nil,
          recall_at_5: nil,
          precision_at_3: nil,
          precision_at_5: nil,
          result_set_precision_at_3: nil,
          result_set_precision_at_5: nil,
          mrr: nil,
          ndcg_at_5: nil
        }
      end

      if expected_ids.empty?
        # Target product was expected in ground truth, but not found in catalog
        return {
          is_no_match: false,
          classification: :fn,
          recall_at_3: 0.0,
          recall_at_5: 0.0,
          precision_at_3: 0.0,
          precision_at_5: 0.0,
          result_set_precision_at_3: 0.0,
          result_set_precision_at_5: 0.0,
          mrr: 0.0,
          ndcg_at_5: 0.0
        }
      end

      {
        is_no_match: false,
        classification: classification,
        recall_at_3: recall_at_k(retrieved_ids, expected_ids, 3),
        recall_at_5: recall_at_k(retrieved_ids, expected_ids, 5),
        precision_at_3: precision_at_k(retrieved_ids, expected_ids, 3),
        precision_at_5: precision_at_k(retrieved_ids, expected_ids, 5),
        result_set_precision_at_3: result_set_precision_at_k(retrieved_ids, expected_ids, 3),
        result_set_precision_at_5: result_set_precision_at_k(retrieved_ids, expected_ids, 5),
        mrr: reciprocal_rank(retrieved_ids, expected_ids),
        ndcg_at_5: ndcg_at_k(retrieved_ids, expected_ids, 5)
      }
    end

    def classify_query(retrieved, expected, is_no_match: nil)
      no_match = is_no_match.nil? ? expected.blank? : is_no_match
      if no_match
        retrieved.empty? ? :tn : :fp
      else
        hits = ((retrieved.slice(0, 5) || []).uniq & expected.uniq)
        hits.any? ? :tp : :fn
      end
    end

    def recall_at_k(retrieved, expected, k)
      return nil if expected.blank?

      top_k = (retrieved.slice(0, k) || []).uniq
      hits = (top_k & expected.uniq).length
      (hits.to_f / expected.uniq.length).round(4)
    end

    def precision_at_k(retrieved, expected, k)
      return nil if expected.blank?
      return 0.0 if k.to_i <= 0

      top_k = (retrieved.slice(0, k) || []).uniq
      hits = (top_k & expected.uniq).length
      (hits.to_f / k).round(4)
    end

    def result_set_precision_at_k(retrieved, expected, k)
      return nil if expected.blank?

      top_k = (retrieved.slice(0, k) || []).uniq
      return 0.0 if top_k.empty?

      hits = (top_k & expected.uniq).length
      (hits.to_f / top_k.length).round(4)
    end

    def reciprocal_rank(retrieved, expected)
      return nil if expected.blank?

      retrieved.uniq.each_with_index do |id, idx|
        return (1.0 / (idx + 1)).round(4) if expected.include?(id)
      end

      0.0
    end

    def ndcg_at_k(retrieved, expected, k)
      return nil if expected.blank?

      top_k = (retrieved.slice(0, k) || []).uniq
      expected_uniq = expected.uniq

      dcg = 0.0
      top_k.each_with_index do |id, idx|
        if expected_uniq.include?(id)
          dcg += 1.0 / Math.log2(idx + 2)
        end
      end

      idcg = 0.0
      [expected_uniq.length, k].min.times do |i|
        idcg += 1.0 / Math.log2(i + 2)
      end

      return 0.0 if idcg.zero?

      (dcg / idcg).round(4)
    end

    def calculate_classification_summary(results, method: :hybrid_metrics)
      in_cat = results.select { |r| r.expected_count.positive? }
      no_match = results.select { |r| r.expected_count.zero? }

      tp = in_cat.count { |r| r.public_send(method)[:classification] == :tp }
      fn = in_cat.count { |r| r.public_send(method)[:classification] == :fn }
      tn = no_match.count { |r| r.public_send(method)[:classification] == :tn }
      fp = no_match.count { |r| r.public_send(method)[:classification] == :fp }

      rejection_rate = (tn + fp).positive? ? (tn.to_f / (tn + fp)).round(4) : 1.0
      out_of_catalog_fp_rate = (tn + fp).positive? ? (fp.to_f / (tn + fp)).round(4) : 0.0
      in_catalog_hit_rate = (tp + fn).positive? ? (tp.to_f / (tp + fn)).round(4) : 0.0

      ClassificationSummary.new(
        total_cases: results.length,
        in_catalog_cases: in_cat.length,
        no_match_cases: no_match.length,
        tp: tp,
        fn: fn,
        tn: tn,
        fp: fp,
        successful_rejection_rate: rejection_rate,
        out_of_catalog_fp_rate: out_of_catalog_fp_rate,
        in_catalog_hit_rate: in_catalog_hit_rate
      )
    end

    def calculate_ranking_micro_averages(results, method: :hybrid_metrics)
      in_cat = results.select { |r| r.expected_count.positive? }
      return {} if in_cat.empty?

      keys = [
        :recall_at_3,
        :recall_at_5,
        :precision_at_3,
        :precision_at_5,
        :result_set_precision_at_3,
        :result_set_precision_at_5,
        :mrr,
        :ndcg_at_5
      ]

      aggregated = {}
      keys.each do |key|
        values = in_cat.map { |r| r.public_send(method)[key] }.compact
        aggregated[key] = values.any? ? (values.sum / values.length.to_f).round(4) : 0.0
      end

      aggregated
    end

    def calculate_ranking_macro_averages(results, method: :hybrid_metrics)
      in_cat = results.select { |r| r.expected_count.positive? }
      return {} if in_cat.empty?

      grouped = in_cat.group_by(&:category)
      keys = [
        :recall_at_3,
        :recall_at_5,
        :precision_at_3,
        :precision_at_5,
        :result_set_precision_at_3,
        :result_set_precision_at_5,
        :mrr,
        :ndcg_at_5
      ]

      category_micro_avgs = grouped.values.map do |cat_results|
        keys.each_with_object({}) do |key, h|
          vals = cat_results.map { |r| r.public_send(method)[key] }.compact
          h[key] = vals.any? ? (vals.sum / vals.length.to_f).round(4) : 0.0
        end
      end

      macro_aggregated = {}
      keys.each do |key|
        vals = category_micro_avgs.map { |h| h[key] }
        macro_aggregated[key] = (vals.sum / vals.length.to_f).round(4)
      end

      macro_aggregated
    end
  end
end
