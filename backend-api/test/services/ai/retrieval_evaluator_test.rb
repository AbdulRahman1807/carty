# frozen_string_literal: true

require "test_helper"

module Ai
  class RetrievalEvaluatorTest < ActiveSupport::TestCase
    setup do
      @store = organizations(:default)
      @evaluator = RetrievalEvaluator.new(store: @store)
    end

    test "benchmark cases include all mandatory query dimensions" do
      categories = RetrievalEvaluator::BENCHMARK_CASES.map(&:category).uniq

      assert_includes categories, "exact_name"
      assert_includes categories, "synonyms_paraphrases"
      assert_includes categories, "attribute_based"
      assert_includes categories, "category_level"
      assert_includes categories, "price_constrained"
      assert_includes categories, "stock_constrained"
      assert_includes categories, "ambiguous"
      assert_includes categories, "no_match"
    end

    test "correctly computes recall_at_k" do
      expected = [1, 2, 3]

      # 2 out of 3 retrieved in top 3
      assert_equal 0.6667, @evaluator.send(:recall_at_k, [1, 2, 99], expected, 3)

      # 3 out of 3 retrieved in top 5
      assert_equal 1.0, @evaluator.send(:recall_at_k, [99, 1, 2, 3], expected, 5)

      # 0 retrieved
      assert_equal 0.0, @evaluator.send(:recall_at_k, [98, 99], expected, 3)

      # Empty expected and retrieved is 1.0 (true negative)
      assert_equal 1.0, @evaluator.send(:recall_at_k, [], [], 3)
    end

    test "correctly computes precision_at_k" do
      expected = [1, 2]

      # 2 out of 2 in top 2
      assert_equal 1.0, @evaluator.send(:precision_at_k, [1, 2], expected, 2)

      # 1 out of 3 in top 3
      assert_equal 0.3333, @evaluator.send(:precision_at_k, [1, 98, 99], expected, 3)

      # Empty expected and retrieved is 1.0
      assert_equal 1.0, @evaluator.send(:precision_at_k, [], [], 3)
    end

    test "correctly computes reciprocal rank (MRR component)" do
      expected = [10]

      # Rank 1 -> 1.0
      assert_equal 1.0, @evaluator.send(:reciprocal_rank, [10, 20, 30], expected)

      # Rank 2 -> 0.5
      assert_equal 0.5, @evaluator.send(:reciprocal_rank, [20, 10, 30], expected)

      # Rank 3 -> 0.3333
      assert_equal 0.3333, @evaluator.send(:reciprocal_rank, [20, 30, 10], expected)

      # Not found -> 0.0
      assert_equal 0.0, @evaluator.send(:reciprocal_rank, [20, 30, 40], expected)
    end

    test "correctly computes ndcg_at_k" do
      expected = [1, 2]

      # Ideal ranking: [1, 2] -> nDCG = 1.0
      assert_equal 1.0, @evaluator.send(:ndcg_at_k, [1, 2], expected, 5)

      # Inverted ranking with an irrelevant item at pos 0: [99, 1, 2] -> nDCG < 1.0
      ndcg_suboptimal = @evaluator.send(:ndcg_at_k, [99, 1, 2], expected, 5)
      assert ndcg_suboptimal < 1.0
      assert ndcg_suboptimal > 0.0

      # Zero matches -> 0.0
      assert_equal 0.0, @evaluator.send(:ndcg_at_k, [98, 99], expected, 5)
    end

    test "evaluator runs end-to-end and produces summary metrics" do
      mock_provider = FakeEmbeddingProvider.new
      evaluator = RetrievalEvaluator.new(store: @store, provider: mock_provider)

      summary = evaluator.evaluate

      assert_equal RetrievalEvaluator::BENCHMARK_CASES.length, summary.total_cases
      assert summary.semantic_summary.key?(:mrr)
      assert summary.semantic_summary.key?(:recall_at_3)
      assert summary.semantic_summary.key?(:precision_at_3)
      assert summary.semantic_summary.key?(:ndcg_at_5)
      assert summary.lexical_summary.key?(:mrr)
      assert_equal summary.total_cases, summary.detailed_results.length
    end
  end
end
