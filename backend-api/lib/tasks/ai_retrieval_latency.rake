# frozen_string_literal: true

# Full-pipeline retrieval latency (query interpretation, query embedding, keyword, fuzzy and
# semantic search, fusion) against stores of realistic size, in a throwaway database whose name
# ends in _bench. The model calls are not part of it.
#
#   DATABASE_URL=postgresql://postgres:password@db:5432/carty_bench bin/rails ai:retrieval:latency
#   SIZES=1000,5000,20000,50000 QUERIES=200 THREADS=1,4
#
# Products are generated from a vocabulary of product types, materials, colours and styles. The
# stores up to the largest SIZE that is at most REAL_MAX (20,000) are embedded with the real
# model; beyond that, a product is a colour variant of an embedded one and takes its vector plus
# a little noise (marked "synthetic vectors" in the output).
namespace :ai do
  namespace :retrieval do
    desc "Measure full retrieval latency at store sizes (a database whose name ends in _bench only). " \
         "SKIP_LOAD=1 reuses the stores already loaded; VOCABULARY=scan measures spell correction without the word list"
    task latency: :environment do
      require Rails.root.join("lib/ai_eval/retrieval_metrics").to_s
      connection = ActiveRecord::Base.connection
      abort "Run this on a throwaway database whose name ends in _bench (now: #{connection.current_database})." unless connection.current_database.end_with?("_bench")

      sizes = ENV.fetch("SIZES", "1000,5000,20000,50000").split(",").map(&:to_i)
      real_max = ENV.fetch("REAL_MAX", 20_000).to_i
      query_count = ENV.fetch("QUERIES", 200).to_i
      thread_counts = ENV.fetch("THREADS", "1,4").split(",").map(&:to_i)
      skip_load = ENV["SKIP_LOAD"] == "1"
      vocabulary = ENV.fetch("VOCABULARY", "table")
      provider = Ai::EmbeddingProvider.current
      rng = Random.new(7)
      now = Time.current

      types = {
        "Shirts" => %w[shirt blouse polo kurta tunic], "Trousers" => %w[trousers jeans chinos shorts joggers leggings], "Outerwear" => %w[jacket coat parka blazer hoodie cardigan],
        "Footwear" => %w[sneakers boots sandals loafers heels slippers], "Bags" => %w[backpack tote satchel duffel wallet clutch], "Accessories" => %w[belt scarf beanie sunglasses watch necklace],
        "Home" => %w[bedsheet cushion curtain rug towel blanket], "Kitchen" => %w[kettle blender toaster cookware knife-set lunchbox], "Electronics" => %w[headphones speaker charger powerbank keyboard webcam],
        "Sports" => %w[yoga-mat dumbbell skipping-rope water-bottle gym-bag tent],
      }
      materials = %w[Cotton Linen Wool Leather Denim Silk Canvas Steel Ceramic Nylon Polyester Bamboo Suede Fleece Rubber Glass Aluminium Velvet Tweed Jute]
      colours = %w[Black White Navy Olive Maroon Beige Grey Brown Red Blue Green Yellow Pink Tan Charcoal Cream]
      styles = %w[Classic Slim Relaxed Vintage Modern Sporty Premium Everyday Lightweight Heavy-duty Compact Festive]
      uses = ["for everyday use", "for travel", "for the office", "for outdoor adventures", "that makes a thoughtful gift", "for the weekend", "for a busy household", "built to last"]
      unsold = ["surfboard", "refrigerator", "wedding saree", "gaming laptop", "violin", "treadmill", "perfume", "baby stroller", "fishing rod", "drone"]

      type_list = types.flat_map { |category, names| names.map { |n| [category, n] } }
      make_spec = lambda do |i, base: nil|
        if base
          base.merge(colour: colours[(colours.index(base[:colour]) + 1 + (i % 7)) % colours.size], idx: i, base_idx: base[:idx])
        else
          category, type = type_list[rng.rand(type_list.size)]
          { idx: i, category: category, type: type, material: materials.sample(random: rng), colour: colours.sample(random: rng),
            style: styles.sample(random: rng), use: uses.sample(random: rng), price: rng.rand(199..9999), }
        end
      end
      display = ->(spec) { spec[:type].tr("-", " ") }
      name_of = ->(spec) { "#{spec[:style]} #{spec[:colour]} #{spec[:material]} #{display.call(spec).split.map(&:capitalize).join(' ')} #{spec[:idx]}" }
      description_of = lambda do |spec|
        "#{spec[:style]} #{spec[:material].downcase} #{display.call(spec)} in #{spec[:colour].downcase}, #{spec[:use]}. " \
          "Well made from #{spec[:material].downcase} and designed for #{spec[:category].downcase} lovers."
      end

      real_count = [sizes.max, real_max].min
      base_specs = Array.new(real_count) { |i| make_spec.call(i) }
      specs = base_specs + Array.new([sizes.max - real_count, 0].max) { |j| make_spec.call(real_count + j, base: base_specs[rng.rand(real_count)]) }

      if skip_load
        orgs = Organization.order(:id).index_by { |org| Product.where(org_id: org.id).count }.slice(*sizes)
        abort "No loaded store has each of #{sizes.join(', ')} products; run without SKIP_LOAD first." if orgs.size != sizes.size
      else
        puts "Resetting #{connection.current_database} and loading stores of #{sizes.join(', ')} products..."
        connection.execute("TRUNCATE products, product_variants, product_attributes, categories, organizations RESTART IDENTITY CASCADE")
        connection.execute("DROP INDEX IF EXISTS index_products_on_embedding_cosine")
        vectors = {}

        load_store = lambda do |size|
          org = Organization.create!(name: "Bench #{size}", slug: "bench-#{size}", status: "published")
          categories = types.keys.index_with { |name| Category.create!(name: name, organization: org).id }
          specs.first(size).each_slice(2000) do |slice|
            rows = slice.map do |spec|
              { org_id: org.id, category_id: categories[spec[:category]], name: name_of.call(spec), slug: "p-#{spec[:idx]}", description: description_of.call(spec),
                status: "active", created_at: now, updated_at: now, }
            end
            ids = Product.insert_all!(rows, returning: %w[id]).rows.flatten # rubocop:disable Rails/SkipsModelValidations -- synthetic rows
            ProductVariant.insert_all!(ids.each_with_index.map { |id, k| { product_id: id, sku: "B#{org.id}-#{id}", name: "Standard", price: slice[k][:price], stock: rng.rand(0..20), is_active: true, created_at: now, updated_at: now } }) # rubocop:disable Rails/SkipsModelValidations -- synthetic rows
            ProductAttribute.insert_all!(ids.each_with_index.flat_map { |id, k| [["Material", slice[k][:material]], ["Colour", slice[k][:colour]]].map { |key, value| { product_id: id, key: key, value: value, created_at: now, updated_at: now } } }) # rubocop:disable Rails/SkipsModelValidations -- synthetic rows
            Product.refresh_search_terms(ids)
            slice.each_with_index { |spec, k| vectors[[org.id, spec[:idx]]] = ids[k] }
          end
          org
        end

        orgs = sizes.sort.index_with { |size| load_store.call(size) }

        # Embed the real products once, in the largest store that holds them, then copy the vectors.
        source_size = sizes.select { |s| s <= real_count }.max
        embed_org = orgs[source_size]
        puts "Embedding #{source_size} products with #{provider.model_id} ..."
        by_idx = {}
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        Ai::ProductDocumentBuilder.batch_scope(Product.where(org_id: embed_org.id)).find_in_batches(batch_size: 500) do |batch|
          batch.each do |product|
            document = Ai::ProductDocumentBuilder.build(product)
            by_idx[product.slug.delete_prefix("p-").to_i] = [provider.generate_embedding(document, input_type: :document), Ai::ProductDocumentBuilder.source_hash_for_text(document)]
          end
          puts format("  %d / %d  (%.0fs)", by_idx.size, source_size, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
        end
        noise = lambda do |vector|
          jittered = vector.map { |x| x + ((rng.rand - 0.5) * 0.02) }
          norm = Math.sqrt(jittered.sum { |x| x * x })
          jittered.map { |x| x / norm }
        end
        orgs.each_value do |org|
          Product.where(org_id: org.id).in_batches(of: 2000) do |batch|
            rows = batch.pluck(:id, :slug).filter_map do |id, slug|
              idx = slug.delete_prefix("p-").to_i
              spec = specs[idx]
              vector, hash = by_idx[spec[:base_idx] || idx]
              next unless vector

              { id: id, embedding: spec[:base_idx] ? noise.call(vector) : vector, embedding_source_hash: hash, embedding_model: provider.model_id, embedded_at: now }
            end
            rows.each { |row| Product.where(id: row[:id]).update_all(row.except(:id)) } # rubocop:disable Rails/SkipsModelValidations -- synthetic vectors
          end
        end
        connection.execute("SET max_parallel_maintenance_workers = 0")
        puts "Building the HNSW index ..."
        connection.execute("CREATE INDEX index_products_on_embedding_cosine ON products USING hnsw (embedding vector_cosine_ops)")
        connection.execute("ANALYZE products")
      end

      # The spell corrector reads the stores' word list, or their products until it has been built.
      CatalogWord.delete_all
      orgs.each_value { |org| Ai::CatalogVocabulary.refresh(org.id) } if vocabulary == "table"
      puts "Spell correction reads: #{vocabulary == 'table' ? 'the refreshed word list' : 'the products (no word list)'}"

      query_rng = Random.new(8) # apart from the load's, so every run gets the same queries
      typo = lambda do |word|
        next word if word.length < 4

        i = query_rng.rand(1..(word.length - 3))
        word.dup.tap { |w| w[i], w[i + 1] = w[i + 1], w[i] }
      end
      make_query = lambda do
        spec = base_specs[query_rng.rand(base_specs.size)]
        word = display.call(spec)
        case query_rng.rand(100)
        when 0...25 then word
        when 25...45 then "#{spec[:colour].downcase} #{word}"
        when 45...55 then "#{spec[:material].downcase} #{word}"
        when 55...65 then "#{word} under #{(spec[:price] + 500).round(-2)}"
        when 65...75 then typo.call(word)
        when 75...85 then "#{word} #{spec[:use]}"
        when 85...90 then "gift for my #{%w[mother father sister brother friend].sample(random: query_rng)}"
        else unsold.sample(random: query_rng)
        end
      end
      queries = Array.new(query_count) { make_query.call }

      run = lambda do |org, threads|
        queue = Queue.new
        queries.each { |q| queue << q }
        timings = Queue.new
        workers = Array.new(threads) do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              loop do
                text = begin
                  queue.pop(true)
                rescue ThreadError
                  break
                end
                began = Process.clock_gettime(Process::CLOCK_MONOTONIC)
                interpreted = Ai::QueryInterpreter.call(message: text, organization: org)
                interpreted_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
                result = Ai::HybridRetrievalService.call(organization: org, query: interpreted.search_text.presence || text, filters: interpreted.filters, limit: 8, provider: provider)
                finished = Process.clock_gettime(Process::CLOCK_MONOTONIC)
                timings << { total: (finished - began) * 1000, interpret: (interpreted_at - began) * 1000, retrieve: (finished - interpreted_at) * 1000, rows: result.products.size }
              end
            end
          end
        end
        wall = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        workers.each(&:join)
        wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - wall
        [Array.new(timings.size) { timings.pop }, wall]
      end
      pct = ->(values, fraction) { Ai::RetrievalMetrics.percentile(values, fraction).round }

      puts "\nQuery embedding alone: " + begin
        sample = queries.first(40).map do |text|
          t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          provider.generate_embedding(text, input_type: :query)
          (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000
        end
        "p50 #{pct.call(sample, 0.5)} ms, p95 #{pct.call(sample, 0.95)} ms"
      end
      puts "\n#{queries.size} queries per run (after one warm-up pass); total = interpret + retrieve (embedding, keyword, fuzzy, semantic, fusion)\n\n"
      puts format("%-8s %-10s %7s %7s %7s %7s | %7s %7s | %6s  %s", "store", "threads", "p50", "p95", "p99", "max", "int.p95", "ret.p95", "qps", "vectors")
      orgs.each do |size, org|
        run.call(org, 1)
        thread_counts.each do |threads|
          results, wall = run.call(org, threads)
          totals = results.pluck(:total)
          puts format("%-8d %-10d %7d %7d %7d %7d | %7d %7d | %6.1f  %s", size, threads, pct.call(totals, 0.5), pct.call(totals, 0.95), pct.call(totals, 0.99), totals.max.round,
                      pct.call(results.pluck(:interpret), 0.95), pct.call(results.pluck(:retrieve), 0.95), results.size / wall, size > real_count ? "synthetic vectors beyond #{real_count}" : "real embeddings")
        end
      end
      plan = connection.select_values("EXPLAIN SELECT id FROM products WHERE org_id = #{orgs[sizes.max].id} AND status = 'active' ORDER BY embedding <=> (SELECT embedding FROM products LIMIT 1) LIMIT 50").join(" ")
      puts "\nSemantic search in the largest store: #{plan.include?('products_on_embedding_cosine') ? 'uses the HNSW index' : 'does not use the HNSW index (filter and exact sort)'}"
    end
  end
end
