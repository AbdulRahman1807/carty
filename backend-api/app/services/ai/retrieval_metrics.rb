# frozen_string_literal: true

module Ai
  # The measures the retrieval benchmark reports. All are pure functions of a ranked list and the
  # labelled answers, so they can be checked by hand.
  module RetrievalMetrics
    module_function

    # relevant: { product name => grade }, grade 1 acceptable, 2 the best answer.
    # ranked: product names, best first.

    # The share of the labelled products found anywhere in the list.
    def recall(ranked, relevant)
      return nil if relevant.empty?

      (ranked & relevant.keys).size.fdiv(relevant.size)
    end

    # 1 when a labelled product is among the first k, else 0.
    def hit_at(ranked, relevant, k)
      ranked.first(k).any? { |name| relevant.key?(name) } ? 1.0 : 0.0
    end

    # Reciprocal rank of the first labelled product; 0 when none is found.
    def reciprocal_rank(ranked, relevant)
      index = ranked.index { |name| relevant.key?(name) }
      index ? 1.0 / (index + 1) : 0.0
    end

    # Normalised discounted cumulative gain at k, with gain 2**grade - 1.
    def ndcg(ranked, relevant, k)
      return nil if relevant.empty?

      gain = ->(grade) { (2**grade) - 1 }
      dcg = ranked.first(k).each_with_index.sum { |name, i| gain.call(relevant.fetch(name, 0)) / Math.log2(i + 2) }
      ideal = relevant.values.sort.reverse.first(k).each_with_index.sum { |grade, i| gain.call(grade) / Math.log2(i + 2) }
      ideal.zero? ? nil : dcg / ideal
    end

    # Area under the ROC curve for a score that should be LOWER for the positives (a distance):
    # the chance that a random answerable query scores lower than a random unanswerable one,
    # ties counting half. 0.5 is a coin flip, 1.0 a perfect gate.
    def auroc(positive_scores, negative_scores)
      return nil if positive_scores.empty? || negative_scores.empty?

      wins = positive_scores.sum do |p|
        negative_scores.sum { |n| p < n ? 1.0 : (p == n ? 0.5 : 0.0) }
      end
      wins / (positive_scores.size * negative_scores.size)
    end

    def percentile(values, fraction)
      return nil if values.empty?

      sorted = values.sort
      sorted[[(fraction * sorted.size).ceil - 1, 0].max]
    end

    def mean(values)
      values = values.compact
      values.empty? ? nil : values.sum.fdiv(values.size)
    end
  end
end
