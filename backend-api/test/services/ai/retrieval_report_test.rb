# frozen_string_literal: true

require "test_helper"
require Rails.root.join("lib/ai_eval/retrieval_benchmark").to_s
require Rails.root.join("lib/ai_eval/retrieval_report").to_s

module Ai
  class RetrievalReportTest < ActiveSupport::TestCase
    def row(id, type, ranked, relevant, split: "held_out", mode: "hybrid", nearest: nil, millis: 10)
      RetrievalBenchmark::Row.new(dataset: "d", id: id, text: id, type: type, split: split, mode: mode, ranked: ranked,
                                  relevant: relevant, ms: millis, nearest: nearest)
    end

    test "metrics count answerable and unanswerable queries separately" do
      rows = [
        row("a", "direct", %w[x y], { "x" => 2 }, nearest: 0.1),
        row("b", "use_case", %w[p q r s], { "s" => 1 }, nearest: 0.18),
        row("c", "use_case", [], { "z" => 1 }, nearest: 0.3),    # answerable but nothing returned
        row("d", "not_sold", [], {}, nearest: 0.28),             # correctly nothing
        row("e", "not_sold", %w[p], {}, nearest: 0.17),          # wrongly something
      ]
      m = RetrievalReport.new(rows).metrics(mode: "hybrid", split: "held_out")

      assert_equal [5, 3, 2], [m[:queries], m[:answerable], m[:unanswerable]]
      assert_in_delta 2.0 / 3, m[:recall], 1e-9 # a: 1, b: 1 (s is in the list), c: 0
      assert_in_delta 1.0 / 3, m[:hit_3], 1e-9  # only a is hit in the top 3
      assert_in_delta 0.5, m[:correct_abstain], 1e-9
      assert_in_delta 0.5, m[:abstain_precision], 1e-9 # two queries returned nothing: c (answerable) and d
      assert_in_delta 1.0 / 3, m[:false_abstain], 1e-9
    end

    test "the gate's AUROC compares the nearest distance of answerable and unanswerable queries" do
      rows = [
        row("a", "direct", %w[x], { "x" => 1 }, nearest: 0.1),
        row("b", "direct", %w[x], { "x" => 1 }, nearest: 0.2),
        row("c", "not_sold", [], {}, nearest: 0.15),
        row("d", "not_sold", [], {}, nearest: 0.3),
      ]

      # pairs: (0.1<0.15) (0.1<0.3) (0.2>0.15) (0.2<0.3) = 3 of 4
      assert_in_delta 0.75, RetrievalReport.new(rows).gate_auroc(split: "held_out"), 1e-9
    end

    test "a paired comparison can set a different mode's rows against a stored baseline" do
      before = [row("a", "direct", %w[p q r s], { "s" => 1 }), row("b", "direct", %w[p q r s], { "s" => 1 })]
      after = [row("a", "direct", %w[s], { "s" => 1 }, mode: "other"), row("b", "direct", %w[s], { "s" => 1 }, mode: "other")]

      result = RetrievalReport.compare(before, after, mode: "other", split: "held_out", before_mode: "hybrid")

      assert_equal 2, result[:hit_3][:n]
      assert_in_delta 1.0, result[:hit_3][:delta], 1e-9
    end

    test "a paired comparison of not-sold queries counts the ones that now get nothing back" do
      before = [row("n1", "not_sold", %w[x], {}), row("n2", "not_sold", [], {}), row("n3", "not_sold", %w[x], {})]
      after = [row("n1", "not_sold", [], {}, mode: "other"), row("n2", "not_sold", [], {}, mode: "other"), row("n3", "not_sold", %w[x], {}, mode: "other")]

      result = RetrievalReport.compare_abstention(before, after, mode: "other", split: "held_out", before_mode: "hybrid")

      assert_equal 3, result[:n]
      assert_in_delta 1.0 / 3, result[:delta], 1e-9
    end

    test "renders a table for every mode" do
      rows = [row("a", "direct", %w[x], { "x" => 1 }, nearest: 0.1), row("a", "direct", %w[x], { "x" => 1 }, mode: "dense", nearest: 0.1),
              row("n", "not_sold", [], {}, nearest: 0.3), row("n", "not_sold", [], {}, mode: "dense", nearest: 0.3),]
      text = RetrievalReport.new(rows).to_s

      assert_includes text, "held-out queries"
      assert_match(/^hybrid\s+2/, text)
      assert_match(/^dense\s+2/, text)
    end
  end
end
