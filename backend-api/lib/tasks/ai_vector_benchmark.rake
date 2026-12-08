# frozen_string_literal: true

namespace :ai do
  namespace :vectors do
    desc "Measure the semantic search's latency and recall on synthetic vectors (a database whose name ends in _bench only)"
    task benchmark: :environment do
      connection = ActiveRecord::Base.connection
      database = connection.current_database
      abort "This replaces the data of a database. Run it on a throwaway database whose name ends in _bench (now: #{database})." unless database.end_with?("_bench")

      orgs = ENV.fetch("ORGS", 3).to_i
      per_org = ENV.fetch("PER_ORG", 20_000).to_i
      queries = ENV.fetch("QUERIES", 60).to_i
      max_distance = ENV.fetch("MAX_DISTANCE", 0.19).to_f
      dims = Ai.configuration.embedding_dimensions
      model = "bench-model"
      rng = Random.new(42)
      unit = lambda do |vector|
        norm = Math.sqrt(vector.sum { |x| x * x })
        vector.map { |x| (x / norm).round(5) }
      end
      centroids = Array.new(150) { unit.call(Array.new(dims) { rng.rand - 0.5 }) }

      puts "Seeding #{orgs} stores x #{per_org} products (#{orgs * per_org} vectors of #{dims} dimensions); the HNSW index is built after loading..."
      connection.execute("TRUNCATE products, product_variants, categories, organizations RESTART IDENTITY CASCADE")
      connection.execute("DROP INDEX IF EXISTS index_products_on_embedding_cosine")
      now = Time.current
      vectors = {}
      org_ids = Array.new(orgs) { |i| Organization.create!(name: "Bench #{i}", slug: "bench-#{i}").id }
      org_ids.each do |org_id|
        category = Category.create!(name: "Bench", organization: Organization.find(org_id))
        per_org.times.each_slice(2000) do |slice|
          rows = slice.map do |i|
            vector = unit.call(centroids[rng.rand(centroids.size)].map { |x| x + ((rng.rand - 0.5) * 0.08) })
            { org_id: org_id, category_id: category.id, name: "P#{org_id}-#{i}", slug: "p#{org_id}-#{i}", status: "active", embedding: vector,
              embedding_model: model, embedded_at: now, embedding_source_hash: "x", created_at: now, updated_at: now, }
          end
          ids = Product.insert_all!(rows, returning: %w[id]).rows.flatten # rubocop:disable Rails/SkipsModelValidations -- synthetic rows
          ids.each_with_index { |id, i| vectors[id] = [org_id, rows[i][:embedding]] }
          ProductVariant.insert_all!(ids.map { |id| { product_id: id, sku: "S#{id}", name: "M", price: rng.rand(100..5000), stock: rng.rand(0..20), is_active: true, created_at: now, updated_at: now } }) # rubocop:disable Rails/SkipsModelValidations -- synthetic rows
        end
      end
      # No parallel workers: a container's default 64 MB of shared memory is too small for them.
      connection.execute("SET max_parallel_maintenance_workers = 0")
      connection.execute("CREATE INDEX index_products_on_embedding_cosine ON products USING hnsw (embedding vector_cosine_ops)")
      connection.execute("ANALYZE products")

      provider = Ai::FakeEmbeddingProvider.new(model_id: model)
      filter_sets = { "store" => {}, "store + max price 1500" => { max_price: 1500 }, "store + in stock + price 500-2500" => { in_stock: true, min_price: 500, max_price: 2500 } }
      strategies = {
        "default (ef_search 40)" => "SET LOCAL hnsw.iterative_scan = off",
        "iterative strict_order" => "SET LOCAL hnsw.iterative_scan = strict_order",
        "iterative, scan cap 5000" => "SET LOCAL hnsw.iterative_scan = strict_order; SET LOCAL hnsw.max_scan_tuples = 5000",
      }
      sample = vectors.to_a.sample(queries, random: rng)
      matching = sample.map { |_, (org_id, vector)| [org_id, unit.call(vector.map { |x| x + ((rng.rand - 0.5) * 0.02) })] }
      missing = Array.new(queries) { [org_ids.sample(random: rng), unit.call(Array.new(dims) { rng.rand - 0.5 })] }

      scope_for = lambda do |org_id, vector, filters|
        service = Ai::ProductRetrievalService.new(org_id: org_id, query_embedding: vector, filters: filters, limit: 50, max_distance: max_distance, provider: provider)
        service.send(:build_scope, vector, model)
      end

      filter_sets.each do |filter_label, filters|
        puts "\n#{filter_label}"
        { "query with matches" => matching, "query with no match" => missing }.each do |kind, set|
          exact = set.map do |org_id, vector|
            ActiveRecord::Base.transaction do
              connection.execute("SET LOCAL enable_indexscan = off; SET LOCAL enable_bitmapscan = off")
              scope_for.call(org_id, vector, filters).pluck(:id)
            end
          end
          strategies.each do |label, setting|
            timings = []
            recalls = []
            returned = []
            set.each_with_index do |(org_id, vector), i|
              started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
              found = ActiveRecord::Base.transaction do
                connection.execute(setting)
                scope_for.call(org_id, vector, filters).pluck(:id)
              end
              timings << ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000)
              returned << found.size
              recalls << (exact[i].empty? ? 1.0 : (found & exact[i]).size.to_f / exact[i].size)
            end
            timings.sort!
            puts format("  %-20s %-26s recall=%.3f rows=%.1f (exact %.1f)  p50=%6.1fms p95=%6.1fms", kind, label, recalls.sum / recalls.size,
                        returned.sum.to_f / returned.size, exact.sum(&:size).to_f / exact.size, timings[timings.size / 2], timings[(timings.size * 0.95).floor])
          end
        end
      end

      org_id, vector = matching.first
      plan = connection.select_values("EXPLAIN #{scope_for.call(org_id, vector, {}).to_sql}").join(" ")
      puts "\nPlan for a store-only query: #{plan.include?('products_on_embedding_cosine') ? 'uses the HNSW index' : 'does not use the HNSW index (exact scan)'}"
    end
  end
end
