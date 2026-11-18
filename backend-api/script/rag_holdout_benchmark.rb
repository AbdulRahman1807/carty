# frozen_string_literal: true

# Held-out retrieval benchmark for the shopping assistant: a realistic catalogue and shopper
# queries the retrieval code was never tuned on (common typos, synonyms, singular/plural,
# attributes, price, things the store doesn't sell). Runs inside a transaction that is rolled
# back, so it leaves nothing behind.
#
#   docker compose exec backend bin/rails runner script/rag_holdout_benchmark.rb
#
# Metrics: Hit@3 (an expected product is in the top 3), MRR (how high the first expected
# product ranks), and for queries the store can't answer, whether nothing was returned.

CATALOGUE = {
  "T-Shirts" => [
    ["Classic Crew Neck T-Shirt", "Soft 100% cotton crew neck tee for everyday wear.", 599, { "Material" => "Cotton", "Fit" => "Regular", "Colour" => "Black" }],
    ["Oversized Graphic Tee", "Relaxed oversized t-shirt with a bold front print.", 799, { "Material" => "Cotton", "Fit" => "Oversized", "Colour" => "White" }],
    ["Polo T-Shirt", "Pique cotton polo with a ribbed collar.", 999, { "Material" => "Cotton", "Colour" => "Navy" }],
  ],
  "Shirts" => [
    ["Slim Fit Oxford Shirt", "Button-down Oxford cotton shirt, slim fit, ideal for office.", 1499, { "Material" => "Cotton", "Fit" => "Slim", "Colour" => "Light Blue" }],
    ["Linen Casual Shirt", "Breathable linen shirt for summer.", 1799, { "Material" => "Linen", "Colour" => "Beige" }],
  ],
  "Jeans" => [
    ["Slim Fit Stretch Jeans", "Mid-rise denim jeans with a touch of stretch.", 1999, { "Material" => "Denim", "Fit" => "Slim", "Colour" => "Dark Blue" }],
    ["Relaxed Fit Jeans", "Comfortable straight-leg denim.", 1799, { "Material" => "Denim", "Fit" => "Relaxed", "Colour" => "Light Blue" }],
  ],
  "Kurtas" => [
    ["Cotton Straight Kurta", "Men's straight kurta in breathable cotton for festive and daily wear.", 1299, { "Material" => "Cotton", "Colour" => "White" }],
    ["Silk Blend Festive Kurta", "Silk blend kurta with mandarin collar for weddings.", 2499, { "Material" => "Silk Blend", "Colour" => "Maroon" }],
  ],
  "Sneakers" => [
    ["Everyday White Sneakers", "Minimal white leather sneakers that go with everything.", 2999, { "Material" => "Leather", "Colour" => "White" }],
    ["Running Shoes Pro", "Lightweight running shoes with cushioned sole for jogging and training.", 3499, { "Colour" => "Grey" }],
    ["Canvas Low-Top Sneakers", "Casual canvas sneakers with rubber sole.", 1499, { "Material" => "Canvas", "Colour" => "Black" }],
  ],
  "Formal Shoes" => [
    ["Leather Oxford Shoes", "Polished leather lace-up oxfords for office and formal occasions.", 3999, { "Material" => "Leather", "Colour" => "Brown" }],
    ["Black Derby Shoes", "Classic black derby formal shoes.", 3499, { "Material" => "Leather", "Colour" => "Black" }],
  ],
  "Watches" => [
    ["Analog Leather Strap Watch", "Minimal analog watch with genuine leather strap.", 2499, { "Strap" => "Leather", "Colour" => "Brown" }],
    ["Stainless Steel Chronograph Watch", "Chronograph wristwatch with steel bracelet, water resistant.", 5999, { "Strap" => "Steel" }],
    ["Fitness Smartwatch", "Smartwatch with heart rate, step tracking and notifications.", 3999, { "Display" => "AMOLED" }],
  ],
  "Headphones" => [
    ["Wireless Noise Cancelling Headphones", "Over-ear Bluetooth headphones with active noise cancellation and 30-hour battery.", 7999, { "Type" => "Over-ear", "Connectivity" => "Bluetooth" }],
    ["True Wireless Earbuds", "In-ear Bluetooth earbuds with charging case.", 1999, { "Type" => "In-ear", "Connectivity" => "Bluetooth" }],
    ["Wired Studio Headphones", "Closed-back wired headphones for studio monitoring.", 4499, { "Type" => "Over-ear", "Connectivity" => "Wired" }],
  ],
  "Speakers" => [
    ["Portable Bluetooth Speaker", "Waterproof portable speaker with deep bass.", 2499, { "Connectivity" => "Bluetooth" }],
    ["Smart Home Speaker", "Voice assistant smart speaker for your living room.", 3999, { "Connectivity" => "Wi-Fi" }],
  ],
  "Backpacks" => [
    ["Laptop Backpack 30L", "Water-resistant backpack with padded laptop compartment for 15.6 inch laptops.", 2199, { "Capacity" => "30L" }],
    ["Leather Travel Backpack", "Full-grain leather backpack for weekend travel.", 4999, { "Material" => "Leather" }],
  ],
  "Kitchen Appliances" => [
    ["Mixer Grinder 750W", "750 watt mixer grinder with three stainless steel jars.", 3299, { "Power" => "750W" }],
    ["Electric Kettle 1.5L", "Stainless steel electric kettle with auto shut-off.", 1199, { "Capacity" => "1.5L" }],
    ["Air Fryer 4L", "Oil-free air fryer with digital controls.", 5499, { "Capacity" => "4L" }],
  ],
  "Bedsheets" => [
    ["Cotton Double Bedsheet Set", "King size 100% cotton double bedsheet with two pillow covers.", 1499, { "Material" => "Cotton", "Size" => "Double" }],
    ["Microfibre Single Bedsheet", "Soft microfibre single bedsheet.", 699, { "Size" => "Single" }],
  ],
}.freeze

# [query, expected product names (any counts), filters]
QUERIES = [
  # Exact and near-exact
  ["Classic Crew Neck T-Shirt", ["Classic Crew Neck T-Shirt"]],
  ["mixer grinder", ["Mixer Grinder 750W"]],
  ["air fryer", ["Air Fryer 4L"]],
  # Typos
  ["tshirt", ["Classic Crew Neck T-Shirt", "Oversized Graphic Tee", "Polo T-Shirt"]],
  ["sneekers", ["Everyday White Sneakers", "Canvas Low-Top Sneakers", "Running Shoes Pro"]],
  ["runnig shoes", ["Running Shoes Pro"]],
  ["hedphones", ["Wireless Noise Cancelling Headphones", "Wired Studio Headphones", "True Wireless Earbuds"]],
  ["noise canceling headphnes", ["Wireless Noise Cancelling Headphones"]],
  ["blutooth speaker", ["Portable Bluetooth Speaker"]],
  ["slim fit jeens", ["Slim Fit Stretch Jeans"]],
  ["laptop bakpack", ["Laptop Backpack 30L"]],
  ["kurtha", ["Cotton Straight Kurta", "Silk Blend Festive Kurta"]],
  ["mixer grindr", ["Mixer Grinder 750W"]],
  ["electrik kettle", ["Electric Kettle 1.5L"]],
  ["double bedshet", ["Cotton Double Bedsheet Set"]],
  ["leathr watch", ["Analog Leather Strap Watch"]],
  ["smart wach", ["Fitness Smartwatch"]],
  # Synonyms and paraphrases
  ["trainers for jogging", ["Running Shoes Pro"]],
  ["rucksack for my laptop", ["Laptop Backpack 30L"]],
  ["earphones", ["True Wireless Earbuds"]],
  ["wristwatch", ["Analog Leather Strap Watch", "Stainless Steel Chronograph Watch", "Fitness Smartwatch"]],
  ["formal shoes for office", ["Leather Oxford Shoes", "Black Derby Shoes"]],
  ["something to make tea water hot", ["Electric Kettle 1.5L"]],
  ["ethnic wear for a wedding", ["Silk Blend Festive Kurta"]],
  ["fitness tracker", ["Fitness Smartwatch"]],
  # Singular / plural and category browsing
  ["watches", ["Analog Leather Strap Watch", "Stainless Steel Chronograph Watch", "Fitness Smartwatch"]],
  ["jean", ["Slim Fit Stretch Jeans", "Relaxed Fit Jeans"]],
  ["shirts", ["Slim Fit Oxford Shirt", "Linen Casual Shirt"]],
  ["speakers", ["Portable Bluetooth Speaker", "Smart Home Speaker"]],
  # Attributes
  ["white leather sneakers", ["Everyday White Sneakers"]],
  ["cotton kurta", ["Cotton Straight Kurta"]],
  ["linen shirt for summer", ["Linen Casual Shirt"]],
  ["wired headphones", ["Wired Studio Headphones"]],
  # Price
  ["headphones under 2500", ["True Wireless Earbuds"], { max_price: 2500 }],
  ["sneakers under 2000", ["Canvas Low-Top Sneakers"], { max_price: 2000 }],
  # Not sold here: nothing should come back
  ["iphone 15", []],
  ["refrigerator", []],
  ["sofa set", []],
  ["gaming laptop", []],
  ["saree", []],
].freeze

def build_catalogue
  org = Organization.create!(name: "Holdout Benchmark", slug: "holdout-#{SecureRandom.hex(4)}", status: "published")
  CATALOGUE.each do |category_name, products|
    category = Category.create!(name: category_name, org_id: org.id)
    products.each_with_index do |(name, description, price, attrs), i|
      product = Product.create!(organization: org, category: category, name: name, description: description, status: "active",
                                variants_attributes: [{ name: "Standard", sku: "HB-#{category.id}-#{i}", price: price, stock: 10, is_active: true }])
      attrs.each { |key, value| product.product_attributes.create!(key: key, value: value) }
    end
  end
  # The keyword index is refreshed after commit, which never comes in this rolled-back run.
  Product.refresh_search_terms(Product.where(org_id: org.id).ids)
  Product.where(org_id: org.id).find_each { |p| GenerateProductEmbeddingJob.perform_now(p.id) }
  org
end

def run_benchmark(org, label)
  rows = QUERIES.map do |query, expected, filters|
    # As the chat does: the interpreter turns "under 2500" into a price filter.
    interpreted = Ai::QueryInterpreter.call(message: query, organization: org)
    result = Ai::HybridRetrievalService.call(organization: org, query: interpreted.search_text,
                                             filters: interpreted.filters.merge(filters || {}), limit: 5)
    names = result.success? ? result.products.map(&:name) : []
    if expected.empty?
      { query: query, kind: :none, ok: names.empty?, got: names }
    else
      rank = names.index { |n| expected.include?(n) }
      { query: query, kind: :hit, ok: rank && rank < 3, rr: rank ? 1.0 / (rank + 1) : 0.0, got: names, error: (result.error unless result.success?) }
    end
  end

  hits = rows.select { |r| r[:kind] == :hit }
  nones = rows.select { |r| r[:kind] == :none }
  puts "== #{label}"
  puts format("Hit@3 %.2f (%d/%d)  MRR %.2f  Not-sold rejected %d/%d", hits.count { |r| r[:ok] }.to_f / hits.size, hits.count { |r| r[:ok] }, hits.size,
              hits.sum { |r| r[:rr] } / hits.size, nones.count { |r| r[:ok] }, nones.size)
  rows.reject { |r| r[:ok] }.each { |r| puts "  MISS  #{r[:query].ljust(34)} got: #{r[:got].first(3).join(' | ')}#{" (#{r[:error]})" if r[:error]}" }
end

# BENCHMARK_CALIBRATE=1: instead of the benchmark, the embedding model's cosine distances, to
# choose its relevance cut-off (EmbeddingProvider#max_relevant_distance): the distance to the
# right product for each query that has one, and to the nearest product for those that don't.
# The cut-off belongs between the two.
def calibrate(org)
  matching = []
  unrelated = []
  QUERIES.each do |query, expected, filters|
    result = Ai::ProductRetrievalService.call(organization: org, query: query, filters: filters || {}, limit: 50, max_distance: 2.0)
    hits = result.hits
    if expected.empty?
      nearest = hits.first
      unrelated << nearest.cosine_distance
      puts format("  not sold  %-34s nearest %.4f (%s)", query, nearest.cosine_distance, nearest.product.name)
    else
      right = hits.find { |hit| expected.include?(hit.product.name) }
      matching << right.cosine_distance
      puts format("  sold      %-34s right %.4f  nearest %.4f (%s)", query, right.cosine_distance, hits.first.cosine_distance, hits.first.product.name)
    end
  end
  puts format("Right product: max %.4f, median %.4f.  Not sold, nearest: min %.4f, median %.4f",
              matching.max, matching.sort[matching.size / 2], unrelated.min, unrelated.sort[unrelated.size / 2])
end

ActiveRecord::Base.transaction do
  org = build_catalogue
  if ENV["BENCHMARK_CALIBRATE"].present?
    calibrate(org)
  else
    run_benchmark(org, ENV.fetch("BENCHMARK_LABEL", "current pipeline (#{Ai.configuration.embedding_provider} embeddings)"))
  end
  raise ActiveRecord::Rollback
end
