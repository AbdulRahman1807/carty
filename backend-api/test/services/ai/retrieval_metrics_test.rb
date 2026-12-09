# frozen_string_literal: true

require "test_helper"

module Ai
  class RetrievalMetricsTest < ActiveSupport::TestCase
    M = RetrievalMetrics

    test "recall is the share of labelled products found" do
      assert_in_delta 0.5, M.recall(%w[a x b2], { "a" => 2, "b" => 1 }), 1e-9
      assert_in_delta 1.0, M.recall(%w[a b], { "a" => 2, "b" => 1 }), 1e-9
      assert_nil M.recall(%w[a], {})
    end

    test "hit at k and reciprocal rank look at where the first labelled product is" do
      relevant = { "c" => 1 }

      assert_equal 1.0, M.hit_at(%w[a b c], relevant, 3)
      assert_equal 0.0, M.hit_at(%w[a b c], relevant, 2)
      assert_in_delta 1.0 / 3, M.reciprocal_rank(%w[a b c], relevant), 1e-9
      assert_equal 0.0, M.reciprocal_rank(%w[a b], relevant)
    end

    test "ndcg is 1 for the ideal order and lower when the best answer is ranked below a lesser one" do
      relevant = { "best" => 2, "ok" => 1 }

      assert_in_delta 1.0, M.ndcg(%w[best ok], relevant, 5), 1e-9
      # gains 3 and 1: ideal = 3 + 1/log2(3); swapped = 1 + 3/log2(3)
      swapped = (1 + (3 / Math.log2(3))) / (3 + (1 / Math.log2(3)))
      assert_in_delta swapped, M.ndcg(%w[ok best], relevant, 5), 1e-9
      assert_in_delta 0.0, M.ndcg(%w[x y], relevant, 5), 1e-9
      assert_nil M.ndcg(%w[a], {}, 5)
    end

    test "auroc is 1 when every answerable query scores lower than every unanswerable one" do
      assert_in_delta 1.0, M.auroc([0.1, 0.15], [0.2, 0.3]), 1e-9
      assert_in_delta 0.0, M.auroc([0.3], [0.1]), 1e-9
      assert_in_delta 0.5, M.auroc([0.2], [0.2]), 1e-9
      assert_in_delta 0.75, M.auroc([0.1, 0.25], [0.2, 0.3]), 1e-9 # 3 of 4 pairs ordered correctly
      assert_nil M.auroc([], [0.1])
    end

    test "percentile picks the nearest rank" do
      assert_equal 5, M.percentile([5, 1, 3, 2, 4], 0.95)
      assert_equal 3, M.percentile([5, 1, 3, 2, 4], 0.5)
    end
  end
end
