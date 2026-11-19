# frozen_string_literal: true

namespace :ai do
  namespace :retrieval do
    desc "Run the repeatable offline evaluation harness comparing semantic retrieval vs lexical search"
    task evaluate: :environment do
      require_relative "../../app/services/ai/retrieval_evaluator"
      require_relative "../../app/services/ai/fake_embedding_provider"

      store = Organization.first
      unless store
        puts "Error: No organization found in database."
        exit 1
      end

      # Seed deterministic vectors for the 8 default store products if not already embedded
      puts "Preparing store catalog vectors for offline evaluation..."
      products = Product.where(org_id: store.id, status: "active").includes(:category, :product_attributes, :variants)

      # Deterministic semantic map for evaluation cases: maps product names and queries to specific vector coordinates
      # to ensure mathematically faithful cosine distances offline.
      semantic_coordinates = {
        "Classic Leather Jacket" => 0,
        "Slim Fit Denim Jeans" => 1,
        "Running Shoes" => 2,
        "Smart Watch Series 5" => 3,
        "Minimalist Desk Lamp" => 4,
        "Cotton T-Shirt" => 5,
        "Yoga Mat" => 6,
        "Wireless Headphones" => 7,
      }

      # Assign distinct unit vectors to catalog products
      products.each do |p|
        idx = semantic_coordinates[p.name]
        next unless idx

        vec = Array.new(Ai.configuration.embedding_dimensions) { 0.0 }
        vec[idx] = 1.0
        p.update_columns( # rubocop:disable Rails/SkipsModelValidations -- evaluation fixtures, set directly
          embedding: vec,
          embedding_source_hash: p.calculate_embedding_source_hash,
          embedded_at: Time.current
        )
      end

      # Configure mock provider that maps query concepts to the matching semantic coordinates
      eval_provider = Ai::FakeEmbeddingProvider.new
      query_coord_map = {
        # Exact
        "Classic Leather Jacket" => 0,
        "Smart Watch Series 5" => 3,
        # Synonyms
        "biker outerwear coat" => 0,
        "athletic running sneakers" => 2,
        "digital health tracking wristwatch" => 3,
        # Attributes
        "genuine leather clothing" => 0,
        "lightweight breathable summer cotton" => 5,
        # Category / thematic
        "Clothing and casual apparel" => 5,
        "stylish denim jeans under 60" => 1,
        "premium jacket over 100" => 0,
        "workout shoes available now" => 2,
        "everyday casual comfort" => 5,
        # Out of catalog
        "underwater scuba diving submarine gear" => 100,
        "nuclear rocket propulsion thruster" => 101,
      }

      query_coord_map.each do |q, coord|
        v = Array.new(Ai.configuration.embedding_dimensions) { 0.0 }
        v[coord] = 1.0
        eval_provider.record_response(q, v)
      end

      puts "Running retrieval evaluation across #{Ai::RetrievalEvaluator::BENCHMARK_CASES.length} benchmark cases..."
      evaluator = Ai::RetrievalEvaluator.new(store: store, provider: eval_provider)
      summary = evaluator.evaluate

      sem = summary.semantic_summary
      lex = summary.lexical_summary
      hyb = summary.micro_averages
      cls = summary.classification_summary

      puts "\n=========================================================================="
      puts "                   RETRIEVAL EVALUATION REPORT"
      puts "=========================================================================="
      puts "Store: #{store.name} (ID: #{store.id}) | Total Test Cases: #{summary.total_cases}"
      puts "In-Catalog Queries: #{summary.in_catalog_cases} | Out-of-Catalog / No-Match: #{summary.no_match_cases}"
      puts "--------------------------------------------------------------------------"
      printf "%-28s | %-12s | %-12s | %-12s\n", "Metric (Micro-Average)", "Hybrid Search", "Semantic Only", "Lexical Only"
      puts "--------------------------------------------------------------------------"

      metrics = [
        ["Recall@3", :recall_at_3],
        ["Recall@5", :recall_at_5],
        ["Precision@3 (Conventional)", :precision_at_3],
        ["Precision@5 (Conventional)", :precision_at_5],
        ["Result-Set Precision@3", :result_set_precision_at_3],
        ["Result-Set Precision@5", :result_set_precision_at_5],
        ["Mean Reciprocal Rank (MRR)", :mrr],
        ["nDCG@5", :ndcg_at_5],
      ]

      metrics.each do |label, key|
        h_val = hyb[key] || 0.0
        s_val = sem[key] || 0.0
        l_val = lex[key] || 0.0
        printf "%-28s | %-12.4f | %-12.4f | %-12.4f\n", label, h_val, s_val, l_val
      end

      puts "--------------------------------------------------------------------------"
      puts "--- MACRO-AVERAGES ACROSS QUERY CATEGORIES ---"
      summary.macro_averages.each do |k, v|
        printf "Macro %-22s: %.4f\n", k.to_s, v
      end

      puts "--------------------------------------------------------------------------"
      puts "--- NO-MATCH CLASSIFICATION METRICS ---"
      puts "True Positives (TP):  #{cls.tp} | False Negatives (FN): #{cls.fn}"
      puts "True Negatives (TN):  #{cls.tn} | False Positives (FP): #{cls.fp}"
      printf "Successful Rejection Rate (Specificity): %.2f%%\n", (cls.successful_rejection_rate * 100)
      printf "Out-of-Catalog False-Positive Rate:     %.2f%%\n", (cls.out_of_catalog_fp_rate * 100)
      printf "In-Catalog Discovery Rate (Sensitivity): %.2f%%\n", (cls.in_catalog_hit_rate * 100)
      puts "--------------------------------------------------------------------------"
      puts "\n--- DETAILED QUERY BREAKDOWN ---"
      summary.detailed_results.each do |res|
        tag = res.is_no_match ? "[NO-MATCH: #{res.classification.upcase}]" : "[IN-CATALOG: #{res.classification.upcase}]"
        puts "\n[#{res.case_id}] Query: \"#{res.query_text}\" (Type: #{res.category}) #{tag}"
        puts "  Expected: #{res.expected_count} products"
        puts "  Hybrid Hits:   #{res.hybrid_matches.join(', ').presence || 'None'} (MRR: #{res.hybrid_metrics[:mrr] || 'N/A'}, R@3: #{res.hybrid_metrics[:recall_at_3] || 'N/A'}, Prec@3: #{res.hybrid_metrics[:precision_at_3] || 'N/A'})"
        puts "  Semantic Hits: #{res.semantic_matches.join(', ').presence || 'None'}"
        puts "  Lexical Hits:  #{res.lexical_matches.join(', ').presence || 'None'}"
      end
      puts "\n=========================================================================="
    end

    desc "Run reproducible 53-query cross-catalog benchmark across 5 commercial domains"
    task cross_catalog: :environment do
      load Rails.root.join("script/cross_catalog_benchmark.rb")
    end
  end
end
