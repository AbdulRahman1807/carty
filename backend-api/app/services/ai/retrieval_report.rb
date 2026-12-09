# frozen_string_literal: true

module Ai
  # Turns the benchmark's rows into the numbers and tables that get reported.
  class RetrievalReport
    M = RetrievalMetrics
    # The embedding cut-off was calibrated on this dataset's queries (LocalEmbeddingProvider#max_relevant_distance).
    TUNED_ON = %w[mixed_retail].freeze

    def initialize(rows)
      @rows = rows
    end

    # Metrics for one mode over the rows that match the filters (split: "dev" / "held_out" / nil for both).
    def metrics(mode:, split: nil, type: nil, dataset: nil)
      rows = select(mode: mode, split: split, type: type, dataset: dataset)
      answerable, unanswerable = rows.partition(&:answerable?)
      abstained = rows.select { |row| row.ranked.empty? }
      {
        queries: rows.size, answerable: answerable.size, unanswerable: unanswerable.size,
        recall: M.mean(answerable.map { |r| M.recall(r.ranked, r.relevant) }),
        hit_3: M.mean(answerable.map { |r| M.hit_at(r.ranked, r.relevant, 3) }),
        mrr: M.mean(answerable.map { |r| M.reciprocal_rank(r.ranked, r.relevant) }),
        ndcg_5: M.mean(answerable.map { |r| M.ndcg(r.ranked, r.relevant, 5) }),
        # of the queries the store can't answer, the share that got nothing back
        correct_abstain: unanswerable.empty? ? nil : unanswerable.count { |r| r.ranked.empty? }.fdiv(unanswerable.size),
        # of the queries that got nothing back, the share the store really couldn't answer
        abstain_precision: abstained.empty? ? nil : abstained.count { |r| !r.answerable? }.fdiv(abstained.size),
        # of the queries the store can answer, the share that got nothing back
        false_abstain: answerable.empty? ? nil : answerable.count { |r| r.ranked.empty? }.fdiv(answerable.size),
        p50_ms: M.percentile(rows.map(&:ms), 0.5), p95_ms: M.percentile(rows.map(&:ms), 0.95),
      }
    end

    # How well the distance to the nearest product separates queries the store can answer from
    # those it can't (the quality of any "close enough?" gate). Independent of the retrieval mode.
    def gate_auroc(split: nil)
      rows = select(mode: modes.first, split: split).reject { |r| r.nearest.nil? }
      answerable, unanswerable = rows.partition(&:answerable?)
      M.auroc(answerable.map(&:nearest), unanswerable.map(&:nearest))
    end

    def modes
      @rows.map(&:mode).uniq
    end

    def types
      @rows.map(&:type).uniq
    end

    def datasets
      @rows.map(&:dataset).uniq
    end

    def to_s
      lines = []
      %w[dev held_out].each do |split|
        lines << "== #{split == 'dev' ? 'dev queries (tune on these)' : 'held-out queries (report these)'}"
        lines << header
        modes.each { |mode| lines << row(mode, metrics(mode: mode, split: split)) }
        gate = gate_auroc(split: split)
        lines << format("   gate: nearest-product distance AUROC %s (1.0 perfect, 0.5 chance)", gate ? format("%.3f", gate) : "n/a")
        lines << ""
      end
      lines << "== held-out, by dataset (#{modes.last}); a dataset marked * was used to choose the current settings, so only the others are clean"
      lines << header("dataset")
      datasets.each do |dataset|
        label = "#{dataset}#{'*' if TUNED_ON.include?(dataset)}"
        lines << row(label.slice(0, 10), metrics(mode: modes.last, split: "held_out", dataset: dataset))
      end
      lines << ""
      lines << "== held-out, by query type (#{modes.last})"
      lines << header("type")
      types.each { |type| lines << row(type, metrics(mode: modes.last, split: "held_out", type: type)) }
      lines << ""
      lines << "== held-out, by query type, hit@3 per mode"
      lines << format("%-10s %s", "type", modes.map { |m| m.ljust(9) }.join)
      types.each do |type|
        cells = modes.map { |m| fmt(metrics(mode: m, split: "held_out", type: type)[:hit_3]).ljust(9) }
        lines << format("%-10s %s", type, cells.join)
      end
      lines.join("\n")
    end

    private

    def select(mode:, split: nil, type: nil, dataset: nil)
      @rows.select do |r|
        r.mode == mode && (split.nil? || r.split == split) && (type.nil? || r.type == type) && (dataset.nil? || r.dataset == dataset)
      end
    end

    def header(label = "mode")
      format("%-10s %5s %7s %6s %6s %6s %9s %8s %9s %7s %7s", label, "n", "recall", "hit@3", "mrr", "ndcg5", "abstain✓", "abst.pr", "false-abs", "p50ms", "p95ms")
    end

    def row(label, stats)
      format("%-10s %5d %7s %6s %6s %6s %9s %8s %9s %7s %7s", label, stats[:queries], fmt(stats[:recall]), fmt(stats[:hit_3]), fmt(stats[:mrr]), fmt(stats[:ndcg_5]),
             fmt(stats[:correct_abstain]), fmt(stats[:abstain_precision]), fmt(stats[:false_abstain]), ms(stats[:p50_ms]), ms(stats[:p95_ms]))
    end

    def fmt(value)
      value.nil? ? "-" : format("%.2f", value)
    end

    def ms(value)
      value.nil? ? "-" : format("%.0f", value)
    end
  end
end
