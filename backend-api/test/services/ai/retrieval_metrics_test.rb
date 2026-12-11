# frozen_string_literal: true

require "test_helper"
require Rails.root.join("lib/ai_eval/retrieval_metrics").to_s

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

    test "wilson interval for 10 of 15 is wide, and stays inside 0 to 1 at the extremes" do
      low, high = M.wilson(10, 15)
      assert_in_delta 0.417, low, 0.005
      assert_in_delta 0.848, high, 0.005

      assert_equal 0.0, M.wilson(0, 10).first
      assert_equal 1.0, M.wilson(10, 10).last
      assert_nil M.wilson(0, 0)
    end

    test "bootstrap interval contains the mean, is repeatable and narrows with more data" do
      small = [1.0, 0.0, 1.0, 1.0, 0.0, 1.0]
      low, high = M.bootstrap_mean_ci(small)
      assert_operator low, :<=, small.sum / 6
      assert_operator high, :>=, small.sum / 6
      assert_equal [low, high], M.bootstrap_mean_ci(small)

      big_low, big_high = M.bootstrap_mean_ci(small * 20)
      assert_operator big_high - big_low, :<, high - low
    end

    test "paired difference interval is above zero when every query improved" do
      low, = M.paired_difference_ci([[0.0, 1.0], [0.5, 1.0], [0.2, 0.9], [0.0, 0.6]])
      assert_operator low, :>, 0.0

      low, high = M.paired_difference_ci([[1.0, 0.0], [0.0, 1.0], [1.0, 1.0], [0.0, 0.0]])
      assert_operator low, :<, 0.0
      assert_operator high, :>, 0.0
    end
  end
end
