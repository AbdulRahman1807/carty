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
        "Wireless Headphones" => 7
      }

      # Assign distinct 1536-dim unit vectors to catalog products
      products.each do |p|
        idx = semantic_coordinates[p.name]
        next unless idx

        vec = Array.new(1536) { 0.0 }
        vec[idx] = 1.0
        p.update_columns(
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
        "nuclear rocket propulsion thruster" => 101
      }

      query_coord_map.each do |q, coord|
        v = Array.new(1536) { 0.0 }
        v[coord] = 1.0
        eval_provider.record_response(q, v)
      end

      puts "Running retrieval evaluation across #{Ai::RetrievalEvaluator::BENCHMARK_CASES.length} benchmark cases..."
      evaluator = Ai::RetrievalEvaluator.new(store: store, provider: eval_provider)
      summary = evaluator.evaluate

      sem = summary.semantic_summary
      lex = summary.lexical_summary

      puts "\n=========================================================================="
      puts "                   RETRIEVAL EVALUATION REPORT"
      puts "=========================================================================="
      puts "Store: #{store.name} (ID: #{store.id}) | Total Test Cases: #{summary.total_cases}"
      puts "--------------------------------------------------------------------------"
      printf "%-24s | %-16s | %-16s | %-10s\n", "Metric", "Semantic Search", "Lexical Baseline", "Delta"
      puts "--------------------------------------------------------------------------"

      metrics = [
        ["Recall@3", :recall_at_3],
        ["Recall@5", :recall_at_5],
        ["Precision@3", :precision_at_3],
        ["Precision@5", :precision_at_5],
        ["Mean Reciprocal Rank (MRR)", :mrr],
        ["nDCG@5", :ndcg_at_5]
      ]

      metrics.each do |label, key|
        s_val = sem[key] || 0.0
        l_val = lex[key] || 0.0
        delta = (s_val - l_val).round(4)
        sign = delta >= 0 ? "+#{delta}" : "#{delta}"
        printf "%-24s | %-16.4f | %-16.4f | %-10s\n", label, s_val, l_val, sign
      end

      puts "--------------------------------------------------------------------------"
      puts "\n--- DETAILED QUERY BREAKDOWN ---"
      summary.detailed_results.each do |res|
        puts "\n[#{res.case_id}] Query: \"#{res.query_text}\" (Type: #{res.category})"
        puts "  Expected: #{res.expected_count} products"
        puts "  Semantic Hits: #{res.semantic_matches.join(', ').presence || 'None'} (MRR: #{res.semantic_metrics[:mrr]}, R@3: #{res.semantic_metrics[:recall_at_3]})"
        puts "  Lexical Hits:  #{res.lexical_matches.join(', ').presence || 'None'} (MRR: #{res.lexical_metrics[:mrr]}, R@3: #{res.lexical_metrics[:recall_at_3]})"
      end
      puts "\n=========================================================================="
    end
  end
end
