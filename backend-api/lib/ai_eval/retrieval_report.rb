# frozen_string_literal: true

require_relative "retrieval_metrics"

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
    def metrics(mode:, split: nil, type: nil, dataset: nil, clean: false)
      rows = select(mode: mode, split: split, type: type, dataset: dataset, clean: clean)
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

    # 95% intervals with the sample sizes behind them. Proportions use the Wilson interval; the
    # graded measures use a bootstrap over queries. clean: leave out the dataset the settings were chosen on.
    def intervals(mode:, split: nil, dataset: nil, clean: false)
      rows = select(mode: mode, split: split, dataset: dataset, clean: clean)
      answerable, unanswerable = rows.partition(&:answerable?)
      hits = answerable.count { |r| (r.ranked.first(3) & r.relevant.keys).any? }
      rejected = unanswerable.count { |r| r.ranked.empty? }
      empty_answerable = answerable.count { |r| r.ranked.empty? }
      {
        n_answerable: answerable.size, n_unanswerable: unanswerable.size,
        hit_3: [answerable.empty? ? nil : hits.fdiv(answerable.size), M.wilson(hits, answerable.size)],
        ndcg_5: [M.mean(answerable.map { |r| M.ndcg(r.ranked, r.relevant, 5) }), M.bootstrap_mean_ci(answerable.map { |r| M.ndcg(r.ranked, r.relevant, 5) })],
        correct_abstain: [unanswerable.empty? ? nil : rejected.fdiv(unanswerable.size), M.wilson(rejected, unanswerable.size)],
        false_abstain: [answerable.empty? ? nil : empty_answerable.fdiv(answerable.size), M.wilson(empty_answerable, answerable.size)],
      }
    end

    # What a change did to the SAME queries: the mean per-query difference in Hit@3 and nDCG@5
    # (after minus before) with a bootstrap interval. before_rows come from a saved earlier run.
    def self.compare(before_rows, after_rows, mode:, split: nil, before_mode: mode)
      before = before_rows.select { |r| r.mode == before_mode && (split.nil? || r.split == split) && r.answerable? }.index_by { |r| [r.dataset, r.id] }
      pairs = after_rows.select { |r| r.mode == mode && (split.nil? || r.split == split) && r.answerable? }.filter_map do |after|
        old = before[[after.dataset, after.id]]
        old && [old, after]
      end
      %i[hit_3 ndcg_5].to_h do |measure|
        value = lambda do |row|
          measure == :hit_3 ? M.hit_at(row.ranked, row.relevant, 3) : M.ndcg(row.ranked, row.relevant, 5)
        end
        deltas = pairs.map { |old, new| [value.call(old), value.call(new)] }
        [measure, { n: pairs.size, delta: M.mean(deltas.map { |a, b| b - a }), ci: M.paired_difference_ci(deltas) }]
      end
    end

    # Paired change in how often the store's not-sold queries get nothing back (1 each time they
    # do), on the queries both runs have, as after minus before.
    def self.compare_abstention(before_rows, after_rows, mode:, split: nil, before_mode: mode)
      pick = ->(rows, wanted) { rows.select { |r| r.mode == wanted && (split.nil? || r.split == split) && !r.answerable? }.index_by { |r| [r.dataset, r.id] } }
      before = pick.call(before_rows, before_mode)
      deltas = pick.call(after_rows, mode).filter_map do |key, after|
        old = before[key]
        old && [old.ranked.empty? ? 1.0 : 0.0, after.ranked.empty? ? 1.0 : 0.0]
      end
      { n: deltas.size, delta: M.mean(deltas.map { |a, b| b - a }), ci: M.paired_difference_ci(deltas) }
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
      lines << interval_section
      lines << ""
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
      lines << ""
      lines << "* ms columns are timings on 30-product stores, not a latency measurement; see rake ai:retrieval:latency for store-size latency."
      lines.join("\n")
    end

    private

    def interval_section
      lines = ["== held-out #{modes.last}, with sample sizes and 95% intervals (answerable n / not-sold n; Wilson for proportions, bootstrap for nDCG)"]
      lines << format("%-14s %9s  %-22s %-22s %-22s %-22s", "scope", "n", "hit@3", "ndcg@5", "not-sold rejected", "answerable got nothing")
      scopes = datasets.map { |d| [d, { dataset: d }] } + [["clean (pooled)", { clean: true }]]
      scopes.each do |label, options|
        iv = intervals(mode: modes.last, split: "held_out", **options)
        cell = ->(key) { interval_cell(*iv[key]) }
        lines << format("%-14s %9s  %-22s %-22s %-22s %-22s", "#{label}#{'*' if TUNED_ON.include?(label)}".slice(0, 14),
                        "#{iv[:n_answerable]}/#{iv[:n_unanswerable]}", cell.call(:hit_3), cell.call(:ndcg_5), cell.call(:correct_abstain), cell.call(:false_abstain))
      end
      lines.join("\n")
    end

    def interval_cell(value, interval)
      return "-" if value.nil? || interval.nil?

      format("%.2f [%.2f-%.2f]", value, interval[0], interval[1])
    end

    def select(mode:, split: nil, type: nil, dataset: nil, clean: false)
      @rows.select do |r|
        r.mode == mode && (split.nil? || r.split == split) && (type.nil? || r.type == type) && (dataset.nil? || r.dataset == dataset) &&
          !(clean && TUNED_ON.include?(r.dataset))
      end
    end

    def header(label = "mode")
      format("%-10s %5s %7s %6s %6s %6s %9s %8s %9s %7s %7s", label, "n", "recall", "hit@3", "mrr", "ndcg5", "abstain✓", "abst.pr", "false-abs", "p50ms*", "p95ms*")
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
