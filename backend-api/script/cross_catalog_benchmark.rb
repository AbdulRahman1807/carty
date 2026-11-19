# frozen_string_literal: true

# Standalone reproducible evaluation runner for Carty RAG cross-catalog benchmark.
# Evaluates 105 independently labeled queries across 5 materially different catalog domains.
#
# Usage:
#   docker compose exec backend bin/rails runner script/cross_catalog_benchmark.rb

ActiveRecord::Base.transaction do
  puts "=========================================================================="
  puts "      CARTY RAG — 5-DOMAIN CROSS-CATALOG BENCHMARK (105 QUERIES)"
  puts "=========================================================================="

  benchmark_org = Organization.create!(
    name: "Benchmark Omni Catalog",
    slug: "benchmark-omni-#{SecureRandom.hex(4)}"
  )
  competitor_org = Organization.create!(
    name: "Competitor Isolated Catalog",
    slug: "comp-iso-#{SecureRandom.hex(4)}"
  )

  # Factory helper
  create_product = ->(org, cat_name, name, desc, sku, price, stock, attrs = {}, embed = true) {
    cat = Category.find_or_create_by!(name: cat_name, org_id: org.id)
    p = Product.create!(
      organization: org,
      category: cat,
      name: name,
      description: desc,
      status: "active",
      variants_attributes: [{
        name: "Standard",
        sku: sku,
        price: price,
        stock: stock,
        is_active: true,
      }]
    )
    attrs.each do |k, v|
      ProductAttribute.create!(product: p, key: k.to_s, value: v.to_s)
    end
    # The keyword index is refreshed after commit, which never comes in this rolled-back run.
    Product.refresh_search_terms(p.id)

    if embed
      GenerateProductEmbeddingJob.perform_now(p.id)
    else
      p.update_columns(embedding: nil, embedded_at: nil, embedding_model: nil)
    end
    p
  }

  puts "Seeding benchmark catalog across 5 commercial domains..."

  # DOMAIN 1: Technical Outdoor & Apparel
  p_1  = create_product.call(benchmark_org, "Apparel & Outerwear", "Waxed Canvas Biker Field Jacket", "Weatherproof heritage waxed cotton motorcycle field jacket with brass hardware", "CLOTH-JKT-01", 220.00, 8, { material: "Waxed Cotton", style: "Biker" })
  p_2  = create_product.call(benchmark_org, "Apparel & Outerwear", "Selvedge Raw Denim Slim Straight Jeans", "14oz Japanese shuttle loom raw indigo denim jeans pants", "CLOTH-JNS-02", 140.00, 15, { fit: "Slim Straight", weight: "14oz" })
  p_3  = create_product.call(benchmark_org, "Footwear & Hiking", "Waterproof Mountain Trail Running Shoes", "Gore-Tex breathable rugged traction footwear for trail ultramarathons", "SHOE-TRL-03", 160.00, 18, { waterproof: "Gore-Tex", terrain: "Mountain Trail" })
  p_4  = create_product.call(benchmark_org, "Apparel & Outerwear", "Merino Wool Thermal Base Layer Crewneck", "200gsm ultralight moisture-wicking Australian merino wool thermal underwear", "CLOTH-MRN-04", 75.00, 25, { material: "100% Merino Wool" })
  p_5  = create_product.call(benchmark_org, "Apparel & Outerwear", "Organic Pima Cotton Casual Tee", "Super-soft crewneck everyday casual cotton tee shirt", "CLOTH-TEE-05", 38.00, 50, { material: "Organic Pima Cotton" }, false)
  create_product.call(benchmark_org, "Footwear & Hiking", "Waterproof Mountaineering Alpine Boots", "Heavy duty alpine climbing boots with Vibram soles", "BOOT-ALP-04", 280.00, 0, { waterproof: "Yes" })

  # DOMAIN 2: High-End Audio & Studio Sound
  p_6  = create_product.call(benchmark_org, "Audio & Acoustics", "Studio Reference Active Noise Cancelling Headphones", "Over-ear planar magnetic ANC studio reference monitoring headphones", "ELEC-HDPH-01", 299.99, 12, { driver: "Planar Magnetic", battery: "40 hours" })
  p_7  = create_product.call(benchmark_org, "Audio & Acoustics", "Audiophile USB-C DAC Headphone Amp", "High-resolution 32-bit portable digital to analog audio converter amplifier", "ELEC-DAC-02", 89.00, 20, { dac_chip: "ESS Sabre ES9038Q2M" })
  p_8  = create_product.call(benchmark_org, "Studio Recording", "Cardioid Dynamic Broadcast Vocal Microphone", "Professional studio podcasting and broadcast vocal dynamic microphone", "ELEC-MIC-03", 199.00, 10, { polar_pattern: "Cardioid", connector: "XLR" })
  p_9  = create_product.call(benchmark_org, "Studio Recording", "Active Nearfield Desktop Studio Monitor Speakers", "Bi-amplified 5-inch reference powered studio monitors pair", "ELEC-SPK-04", 380.00, 5, { amplification: "Bi-Amp Class D", woofer: "5-inch Kevlar" })
  p_10 = create_product.call(benchmark_org, "Audio Accessories", "Braided High-Purity Copper Balanced Audio Cable", "Custom 4.4mm Pentaconn balanced headphone replacement audio cable", "ELEC-CBL-05", 45.00, 40, { conductor: "OCC Monocrystalline Copper" })

  # DOMAIN 3: Ergonomic Workspace & Furniture
  p_11 = create_product.call(benchmark_org, "Workspace Furniture", "Motorized Dual-Motor Height Adjustable Standing Desk", "Anti-collision motorized sit-stand ergonomic desk workstation with memory preset", "FURN-DSK-01", 780.00, 5, { motors: "Dual Motor", frame: "Steel" })
  p_12 = create_product.call(benchmark_org, "Workspace Furniture", "Ergonomic High-Back Breathable Mesh Task Chair", "Pneumatic matrix mesh office desk chair with dynamic lumbar alignment and 3D armrests", "FURN-CHR-02", 340.00, 14, { adjustability: "3D Arms, Lumbar", mesh: "Elastomeric" })
  p_13 = create_product.call(benchmark_org, "Dining Furniture", "Solid Teak Mid-Century Dining Table", "Handcrafted sustainably sourced natural teak wood 6-person dining table", "FURN-TBL-03", 920.00, 4, { material: "Solid Teak", seating: "6 Person" })
  p_14 = create_product.call(benchmark_org, "Architectural Lighting", "Architectural Anti-Glare Recessed LED Downlight", "Dimmable ceiling spotlight fixture 3000K warm white high CRI 95", "FURN-LGT-04", 35.00, 120, { color_temp: "3000K", cri: "95" })
  p_15 = create_product.call(benchmark_org, "Living Room Furniture", "Plush Velvet Upholstered Accent Lounge Armchair", "Jewel-toned mid-century reading club lounge armchair with tapered brass legs", "FURN-ARM-05", 480.00, 7, { upholstery: "Stain-Resistant Velvet" })

  # DOMAIN 4: Specialty Food & Artisanal Beverages
  p_16 = create_product.call(benchmark_org, "Whole Bean Coffee", "Ethiopian Yirgacheffe Single-Origin Washed Whole Beans", "Single origin washed light roast whole bean coffee with jasmine and lemon notes", "COF-ETH-01", 22.50, 45, { roast: "Light", process: "Washed" })
  p_17 = create_product.call(benchmark_org, "Coffee Brewing Tools", "Precision Conical Burr Manual Hand Coffee Grinder", "Machined aluminum body stepped hand coffee mill with 48mm steel burrs", "COF-GRD-02", 115.00, 18, { burr_size: "48mm", material: "CNC Aluminum" })
  p_18 = create_product.call(benchmark_org, "Coffee Brewing Tools", "Temperature Controlled Electric Gooseneck Pour-Over Kettle", "Precision flow variable electric pour-over water kettle 1.0L with hold temperature", "COF-KTL-03", 135.00, 25, { capacity: "1.0 Liter", wattage: "1200W" })
  p_19 = create_product.call(benchmark_org, "Specialty Teas", "Organic Japanese Ceremonial Grade Matcha", "First harvest stone ground green tea powder from Uji Kyoto Japan", "TEA-MTC-04", 38.00, 35, { grade: "Ceremonial", origin: "Uji, Kyoto" })
  p_20 = create_product.call(benchmark_org, "Coffee Brewing Tools", "Digital Precision Gram Scale with Built-In Timer", "Rechargeable 0.1g accuracy coffee brewing scale with auto-tare timer", "COF-SCL-05", 48.00, 30, { accuracy: "0.1g", timer: "Integrated" })

  # DOMAIN 5: Medical Diagnostic & Laboratory Supplies
  p_21 = create_product.call(benchmark_org, "Diagnostic Instruments", "Automated 5-Part Differential Hematology Analyzer", "Clinical blood cell counter for pathology diagnostic laboratories with 60 tests/hr", "MED-HEM-01", 8500.00, 2, { throughput: "60 tests/hr", parameters: "28 Parameters" })
  p_22 = create_product.call(benchmark_org, "Diagnostic Instruments", "UV-Vis ELISA Microplate Spectrophotometer", "Absorbance 96-well microplate reader for biomedical diagnostic assays 200-1000nm", "MED-SPEC-02", 4200.00, 4, { wavelength: "200-1000nm", plates: "96-well" })
  p_23 = create_product.call(benchmark_org, "Laboratory Equipment", "Benchtop High-Speed Clinical Centrifuge 4000 RPM", "Microprocessor controlled blood tube separation centrifuge with safety lid lock", "MED-CENT-03", 1200.00, 8, { max_speed: "4000 RPM", capacity: "8 x 15mL" })
  p_24 = create_product.call(benchmark_org, "Laboratory Storage", "Liquid Nitrogen Cryogenic Specimen Storage Dewar", "Vacuum insulated cryogenic liquid nitrogen tank container for biological preservation", "MED-CRYO-04", 1850.00, 3, { capacity: "35 Liters", static_evap: "0.12 L/day" })
  p_25 = create_product.call(benchmark_org, "Clinical Consumables", "Sterile Powder-Free Medical Nitrile Examination Gloves", "Latex-free textured tactile protective medical grade clinical exam gloves box of 100", "MED-GLV-05", 24.50, 250, { material: "Nitrile", sterile: "Yes" })

  # Competitor store copycat & private category
  Category.find_or_create_by!(name: "Competitor Secret Dept", org_id: competitor_org.id)
  create_product.call(competitor_org, "Apparel & Outerwear", "Waxed Canvas Biker Field Jacket", "Competitor copycat item", "COMP-JKT-01", 199.00, 5)

  puts "Test catalog seeded: 26 benchmark products across 5 domains (plus competitor isolation fixtures)."

  # 105 Independently Labeled Evaluation Queries (21 per domain)
  cases = [
    # =========================================================================
    # DOMAIN 1: Technical Outdoor & Apparel (21 queries: 16 in-catalog, 5 out-of-catalog)
    # =========================================================================
    { domain: "Outdoor & Apparel", id: "app_exact_1", query: "Waxed Canvas Biker Field Jacket", expected: [p_1], class: "exact_name", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_exact_2", query: "Selvedge Raw Denim Slim Straight Jeans", expected: [p_2], class: "exact_name", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_exact_3", query: "Waterproof Mountain Trail Running Shoes", expected: [p_3], class: "exact_name", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_exact_4", query: "Merino Wool Thermal Base Layer Crewneck", expected: [p_4], class: "exact_name", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_exact_5", query: "Organic Pima Cotton Casual Tee", expected: [p_5], class: "missing_embedding", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_sku_1", query: "CLOTH-JKT-01", expected: [p_1], class: "exact_identifier", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_sku_2", query: "CLOTH-JNS-02", expected: [p_2], class: "exact_identifier", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_sku_3", query: "SHOE-TRL-03", expected: [p_3], class: "exact_identifier", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_para_1", query: "weatherproof heritage outdoor coat", expected: [p_1], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_para_2", query: "marathon trail running sneakers", expected: [p_3], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_para_3", query: "ultralight moisture-wicking merino thermal underwear", expected: [p_4], class: "paraphrase", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_typo_1", query: "selvedge denim jeens", expected: [p_2], class: "typo", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_typo_2", query: "mountin trale runing shoes", expected: [p_3], class: "typo", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_cat_1", query: "Apparel & Outerwear", expected: [p_1, p_2, p_4, p_5], class: "broad_category", filters: {}, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_price_1", query: "winter thermal base layer under 100", expected: [p_4], class: "price_constraint", filters: { max_price: 100.0 }, baseline: true },
    { domain: "Outdoor & Apparel", id: "app_stock_1", query: "raw denim jeans in stock", expected: [p_2], class: "stock_constraint", filters: { in_stock: true } },
    # Out-of-catalog (5 queries)
    { domain: "Outdoor & Apparel", id: "app_out_adjacent_1", query: "genuine leather motorcycle jacket", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_out_adjacent_2", query: "neoprene scuba wetsuit", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_out_ambig_1", query: "something stylish to wear this weekend", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_out_term_1", query: "ballistic Kevlar level IV body armor plate", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Outdoor & Apparel", id: "app_out_dist_1", query: "underwater scuba diving submarine gear", expected: [], class: "out_of_catalog", filters: {}, baseline: true },

    # =========================================================================
    # DOMAIN 2: High-End Audio & Studio Sound (21 queries: 16 in-catalog, 5 out-of-catalog)
    # =========================================================================
    { domain: "Audio & Studio", id: "aud_exact_1", query: "Studio Reference Active Noise Cancelling Headphones", expected: [p_6], class: "exact_name", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_exact_2", query: "Audiophile USB-C DAC Headphone Amp", expected: [p_7], class: "exact_name", filters: {} },
    { domain: "Audio & Studio", id: "aud_exact_3", query: "Cardioid Dynamic Broadcast Vocal Microphone", expected: [p_8], class: "exact_name", filters: {} },
    { domain: "Audio & Studio", id: "aud_exact_4", query: "Active Nearfield Desktop Studio Monitor Speakers", expected: [p_9], class: "exact_name", filters: {} },
    { domain: "Audio & Studio", id: "aud_exact_5", query: "Braided High-Purity Copper Balanced Audio Cable", expected: [p_10], class: "exact_name", filters: {} },
    { domain: "Audio & Studio", id: "aud_sku_1", query: "ELEC-HDPH-01", expected: [p_6], class: "exact_identifier", filters: {} },
    { domain: "Audio & Studio", id: "aud_sku_2", query: "ELEC-DAC-02", expected: [p_7], class: "exact_identifier", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_sku_3", query: "ELEC-MIC-03", expected: [p_8], class: "exact_identifier", filters: {} },
    { domain: "Audio & Studio", id: "aud_para_1", query: "over-ear noise cancelling studio monitors", expected: [p_6], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_para_2", query: "high resolution portable digital to analog audio converter", expected: [p_7], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_para_3", query: "broadcast vocal microphone for recording", expected: [p_8], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_typo_1", query: "referance headfones", expected: [p_6], class: "typo", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_typo_2", query: "audiophile usbc dac amplifer", expected: [p_7], class: "typo", filters: {} },
    { domain: "Audio & Studio", id: "aud_cat_1", query: "Audio & Acoustics", expected: [p_6, p_7], class: "broad_category", filters: {}, baseline: true },
    { domain: "Audio & Studio", id: "aud_price_1", query: "headphone DAC amp under 100", expected: [p_7], class: "price_constraint", filters: { max_price: 100.0 }, baseline: true },
    { domain: "Audio & Studio", id: "aud_stock_1", query: "studio monitor speakers in stock", expected: [p_9], class: "stock_constraint", filters: { in_stock: true }, baseline: true },
    # Out-of-catalog (5 queries)
    { domain: "Audio & Studio", id: "aud_out_adjacent_1", query: "true wireless bluetooth earbuds with charging case", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Audio & Studio", id: "aud_out_adjacent_2", query: "vintage vinyl turntable record player", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Audio & Studio", id: "aud_out_ambig_1", query: "make my music sound better", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Audio & Studio", id: "aud_out_term_1", query: "underwater piezoelectric hydrophone array", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Audio & Studio", id: "aud_out_dist_1", query: "commercial agricultural tractor plow", expected: [], class: "out_of_catalog", filters: {}, baseline: true },

    # =========================================================================
    # DOMAIN 3: Ergonomic Workspace & Furniture (21 queries: 16 in-catalog, 5 out-of-catalog)
    # =========================================================================
    { domain: "Workspace & Furniture", id: "furn_exact_1", query: "Motorized Dual-Motor Height Adjustable Standing Desk", expected: [p_11], class: "exact_name", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_exact_2", query: "Ergonomic High-Back Breathable Mesh Task Chair", expected: [p_12], class: "exact_name", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_exact_3", query: "Solid Teak Mid-Century Dining Table", expected: [p_13], class: "exact_name", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_exact_4", query: "Architectural Anti-Glare Recessed LED Downlight", expected: [p_14], class: "exact_name", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_exact_5", query: "Plush Velvet Upholstered Accent Lounge Armchair", expected: [p_15], class: "exact_name", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_sku_1", query: "FURN-DSK-01", expected: [p_11], class: "exact_identifier", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_sku_2", query: "FURN-CHR-02", expected: [p_12], class: "exact_identifier", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_sku_3", query: "FURN-TBL-03", expected: [p_13], class: "exact_identifier", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_para_1", query: "electric standing motorized workstation", expected: [p_11], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_para_2", query: "breathable mesh office chair with lumbar alignment", expected: [p_12], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_para_3", query: "sustainably sourced natural teak wood dining table", expected: [p_13], class: "paraphrase", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_typo_1", query: "ergonimic desk chair", expected: [p_12], class: "typo", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_typo_2", query: "motorized standin desk", expected: [p_11], class: "typo", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_cat_1", query: "Workspace Furniture", expected: [p_11, p_12], class: "broad_category", filters: {}, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_price_1", query: "workspace furniture under 500", expected: [p_12], class: "price_constraint", filters: { max_price: 500.0 }, baseline: true },
    { domain: "Workspace & Furniture", id: "furn_attr_1", query: "solid natural wood dining table for 6", expected: [p_13], class: "attribute_constraint", filters: {}, baseline: true },
    # Out-of-catalog (5 queries)
    { domain: "Workspace & Furniture", id: "furn_out_adjacent_1", query: "carrara white marble executive conference desk", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_out_adjacent_2", query: "ergonomic kneeling posture stool", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_out_ambig_1", query: "something comfortable for my room", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_out_term_1", query: "cleanroom laminar flow biosafety workstation", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Workspace & Furniture", id: "furn_out_dist_1", query: "nuclear centrifuge uranium enrichment valve", expected: [], class: "out_of_catalog", filters: {}, baseline: true },

    # =========================================================================
    # DOMAIN 4: Specialty Food & Artisanal Beverages (21 queries: 16 in-catalog, 5 out-of-catalog)
    # =========================================================================
    { domain: "Coffee & Food", id: "food_exact_1", query: "Ethiopian Yirgacheffe Single-Origin Washed Whole Beans", expected: [p_16], class: "exact_name", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_exact_2", query: "Precision Conical Burr Manual Hand Coffee Grinder", expected: [p_17], class: "exact_name", filters: {} },
    { domain: "Coffee & Food", id: "food_exact_3", query: "Temperature Controlled Electric Gooseneck Pour-Over Kettle", expected: [p_18], class: "exact_name", filters: {} },
    { domain: "Coffee & Food", id: "food_exact_4", query: "Organic Japanese Ceremonial Grade Matcha", expected: [p_19], class: "exact_name", filters: {} },
    { domain: "Coffee & Food", id: "food_exact_5", query: "Digital Precision Gram Scale with Built-In Timer", expected: [p_20], class: "exact_name", filters: {} },
    { domain: "Coffee & Food", id: "food_sku_1", query: "COF-ETH-01", expected: [p_16], class: "exact_identifier", filters: {} },
    { domain: "Coffee & Food", id: "food_sku_2", query: "COF-GRD-02", expected: [p_17], class: "exact_identifier", filters: {} },
    { domain: "Coffee & Food", id: "food_sku_3", query: "TEA-MTC-04", expected: [p_19], class: "exact_identifier", filters: {} },
    { domain: "Coffee & Food", id: "food_para_1", query: "light roast floral jasmine coffee beans", expected: [p_16], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_para_2", query: "stepped manual burr hand coffee mill", expected: [p_17], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_para_3", query: "variable temperature pour-over water kettle", expected: [p_18], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_typo_1", query: "conical burr hand grindr", expected: [p_17], class: "typo", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_typo_2", query: "macha gren tea", expected: [p_19], class: "typo", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_cat_1", query: "Coffee Brewing Tools", expected: [p_17, p_18, p_20], class: "broad_category", filters: {}, baseline: true },
    { domain: "Coffee & Food", id: "food_price_1", query: "specialty coffee beans under 30", expected: [p_16], class: "price_constraint", filters: { max_price: 30.0 } },
    { domain: "Coffee & Food", id: "food_stock_1", query: "ceremonial green tea matcha available now", expected: [p_19], class: "stock_constraint", filters: { in_stock: true }, baseline: true },
    # Out-of-catalog (5 queries)
    { domain: "Coffee & Food", id: "food_out_adjacent_1", query: "commercial dual boiler espresso machine with steam wand", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Coffee & Food", id: "food_out_adjacent_2", query: "single malt peated scotch whisky", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Coffee & Food", id: "food_out_ambig_1", query: "something delicious to drink in the morning", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Coffee & Food", id: "food_out_term_1", query: "supercritical CO2 hop pellet extractor", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Coffee & Food", id: "food_out_dist_1", query: "industrial high speed printing press toner", expected: [], class: "out_of_catalog", filters: {}, baseline: true },

    # =========================================================================
    # DOMAIN 5: Medical Diagnostic & Laboratory Supplies (21 queries: 16 in-catalog, 5 out-of-catalog)
    # =========================================================================
    { domain: "Medical & Lab", id: "med_exact_1", query: "Automated 5-Part Differential Hematology Analyzer", expected: [p_21], class: "exact_name", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_exact_2", query: "UV-Vis ELISA Microplate Spectrophotometer", expected: [p_22], class: "exact_name", filters: {} },
    { domain: "Medical & Lab", id: "med_exact_3", query: "Benchtop High-Speed Clinical Centrifuge 4000 RPM", expected: [p_23], class: "exact_name", filters: {} },
    { domain: "Medical & Lab", id: "med_exact_4", query: "Liquid Nitrogen Cryogenic Specimen Storage Dewar", expected: [p_24], class: "exact_name", filters: {} },
    { domain: "Medical & Lab", id: "med_exact_5", query: "Sterile Powder-Free Medical Nitrile Examination Gloves", expected: [p_25], class: "exact_name", filters: {} },
    { domain: "Medical & Lab", id: "med_sku_1", query: "MED-HEM-01", expected: [p_21], class: "exact_identifier", filters: {} },
    { domain: "Medical & Lab", id: "med_sku_2", query: "MED-SPEC-02", expected: [p_22], class: "exact_identifier", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_sku_3", query: "MED-CENT-03", expected: [p_23], class: "exact_identifier", filters: {} },
    { domain: "Medical & Lab", id: "med_para_1", query: "clinical blood cell testing machine for pathology", expected: [p_21], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_para_2", query: "UV-Vis absorbance ELISA microplate assay reader", expected: [p_22], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_para_3", query: "blood separation lab centrifuge 4000 RPM", expected: [p_23], class: "paraphrase", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_typo_1", query: "hematolgy analyzer", expected: [p_21], class: "typo", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_typo_2", query: "clincal microplate spectrophometer", expected: [p_22], class: "typo", filters: {} },
    { domain: "Medical & Lab", id: "med_cat_1", query: "Diagnostic Instruments", expected: [p_21, p_22], class: "broad_category", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_price_1", query: "protective clinical nitrile gloves under 30", expected: [p_25], class: "price_constraint", filters: { max_price: 30.0 }, baseline: true },
    { domain: "Medical & Lab", id: "med_stock_1", query: "clinical consumables in stock", expected: [p_25], class: "stock_constraint", filters: { in_stock: true }, baseline: true },
    # Out-of-catalog (5 queries)
    { domain: "Medical & Lab", id: "med_out_adjacent_1", query: "magnetic resonance imaging MRI whole body scanner", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Medical & Lab", id: "med_out_adjacent_2", query: "titanium bone graft dental implant", expected: [], class: "out_of_catalog", filters: {}, baseline: true },
    { domain: "Medical & Lab", id: "med_out_ambig_1", query: "help me diagnose a patient in the clinic", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Medical & Lab", id: "med_out_term_1", query: "synchrotron radiation x-ray crystallography beamline", expected: [], class: "out_of_catalog", filters: {} },
    { domain: "Medical & Lab", id: "med_out_dist_1", query: "asphalt road pavement vibratory compactor roller", expected: [], class: "out_of_catalog", filters: {} },
  ]

  # Metric implementations
  eval_recall_k = ->(retrieved, expected, k) {
    return nil if expected.blank?
    top = (retrieved.slice(0, k) || []).uniq
    hits = (top & expected.uniq).length
    (hits.to_f / expected.uniq.length).round(4)
  }

  eval_precision_k = ->(retrieved, expected, k) {
    return nil if expected.blank?
    top = (retrieved.slice(0, k) || []).uniq
    hits = (top & expected.uniq).length
    (hits.to_f / k).round(4)
  }

  eval_result_set_prec_k = ->(retrieved, expected, k) {
    return nil if expected.blank?
    top = (retrieved.slice(0, k) || []).uniq
    return 0.0 if top.empty?
    hits = (top & expected.uniq).length
    (hits.to_f / top.length).round(4)
  }

  eval_recip_rank = ->(retrieved, expected) {
    return nil if expected.blank?
    retrieved.uniq.each_with_index do |id, idx|
      return (1.0 / (idx + 1)).round(4) if expected.include?(id)
    end
    0.0
  }

  eval_ndcg_k = ->(retrieved, expected, k) {
    return nil if expected.blank?
    top = (retrieved.slice(0, k) || []).uniq
    dcg = 0.0
    top.each_with_index do |id, idx|
      dcg += 1.0 / Math.log2(idx + 2) if expected.include?(id)
    end
    idcg = 0.0
    [expected.uniq.length, k].min.times { |i| idcg += 1.0 / Math.log2(i + 2) }
    return 0.0 if idcg.zero?
    (dcg / idcg).round(4)
  }

  eval_classify = ->(retrieved, expected) {
    if expected.present?
      hits = ((retrieved.slice(0, 5) || []).uniq & expected.uniq)
      hits.any? ? :tp : :fn
    else
      retrieved.empty? ? :tn : :fp
    end
  }

  # Execution
  results = []
  domain_groups = Hash.new { |h, k| h[k] = [] }
  class_groups = Hash.new { |h, k| h[k] = [] }

  cases.each do |tc|
    expected_ids = tc[:expected].map(&:id)
    retrieval_res = Ai::HybridRetrievalService.call(
      organization: benchmark_org,
      query: tc[:query],
      filters: tc[:filters],
      limit: 5
    )
    retrieved_ids = retrieval_res.products.map(&:id)
    classification = eval_classify.call(retrieved_ids, expected_ids)

    r_3 = eval_recall_k.call(retrieved_ids, expected_ids, 3)
    p_3 = eval_precision_k.call(retrieved_ids, expected_ids, 3)
    rsp_3 = eval_result_set_prec_k.call(retrieved_ids, expected_ids, 3)
    mrr = eval_recip_rank.call(retrieved_ids, expected_ids)
    ndcg_5 = eval_ndcg_k.call(retrieved_ids, expected_ids, 5)

    data = {
      domain: tc[:domain],
      id: tc[:id],
      query: tc[:query],
      class: tc[:class],
      expected_names: tc[:expected].map(&:name),
      retrieved_names: retrieval_res.products.map(&:name),
      is_no_match: expected_ids.empty?,
      classification: classification,
      recall_at_3: r_3,
      precision_at_3: p_3,
      result_set_prec_at_3: rsp_3,
      mrr: mrr,
      ndcg_at_5: ndcg_5,
      baseline: tc[:baseline] || false,
    }

    results << data
    domain_groups[tc[:domain]] << data
    class_groups[tc[:class]] << data

    if ENV["BENCHMARK_VERBOSE"] == "1" || ENV["BENCHMARK_VERBOSE"] == "2"
      p_val = p_3 ? sprintf("%.4f", p_3) : "N/A"
      r_val = r_3 ? sprintf("%.4f", r_3) : "N/A"
      m_val = mrr ? sprintf("%.4f", mrr) : "N/A"
      n_val = ndcg_5 ? sprintf("%.4f", ndcg_5) : "N/A"
      printf "[%03d] %-20s | Exp:%-2d Ret:%-2d | Cls:%-2s | P@3:%-6s | R@3:%-6s | MRR:%-6s | nDCG@5:%-6s | %s\n",
             results.length, data[:id], data[:expected_names].length, data[:retrieved_names].length,
             data[:classification], p_val, r_val, m_val, n_val, data[:query]
      if ENV["BENCHMARK_VERBOSE"] == "2"
        puts "       Expected:  #{data[:expected_names].inspect}"
        puts "       Retrieved: #{data[:retrieved_names].inspect}"
      end
    end
  end

  in_cat = results.reject { |r| r[:is_no_match] }
  no_match = results.select { |r| r[:is_no_match] }

  # Micro averages
  micro_r_3 = (in_cat.map { |r| r[:recall_at_3] }.compact.sum / in_cat.length).round(4)
  micro_p_3 = (in_cat.map { |r| r[:precision_at_3] }.compact.sum / in_cat.length).round(4)
  micro_rsp_3 = (in_cat.map { |r| r[:result_set_prec_at_3] }.compact.sum / in_cat.length).round(4)
  micro_mrr = (in_cat.map { |r| r[:mrr] }.compact.sum / in_cat.length).round(4)
  micro_ndcg_5 = (in_cat.map { |r| r[:ndcg_at_5] }.compact.sum / in_cat.length).round(4)

  # Domain averages and macro averages
  domain_stats = {}
  domain_groups.each do |domain, list|
    d_in = list.reject { |r| r[:is_no_match] }
    d_nm = list.select { |r| r[:is_no_match] }
    domain_stats[domain] = {
      total: list.length,
      in_cat: d_in.length,
      no_match: d_nm.length,
      recall_at_3: (d_in.map { |r| r[:recall_at_3] }.compact.sum / d_in.length.to_f).round(4),
      precision_at_3: (d_in.map { |r| r[:precision_at_3] }.compact.sum / d_in.length.to_f).round(4),
      result_set_prec_at_3: (d_in.map { |r| r[:result_set_prec_at_3] }.compact.sum / d_in.length.to_f).round(4),
      mrr: (d_in.map { |r| r[:mrr] }.compact.sum / d_in.length.to_f).round(4),
      ndcg_at_5: (d_in.map { |r| r[:ndcg_at_5] }.compact.sum / d_in.length.to_f).round(4),
      tn: d_nm.count { |r| r[:classification] == :tn },
      fp: d_nm.count { |r| r[:classification] == :fp },
      fn: d_in.count { |r| r[:classification] == :fn },
      tp: d_in.count { |r| r[:classification] == :tp },
    }
  end

  macro_r_3 = (domain_stats.values.map { |s| s[:recall_at_3] }.sum / domain_stats.length.to_f).round(4)
  macro_p_3 = (domain_stats.values.map { |s| s[:precision_at_3] }.sum / domain_stats.length.to_f).round(4)
  macro_rsp_3 = (domain_stats.values.map { |s| s[:result_set_prec_at_3] }.sum / domain_stats.length.to_f).round(4)
  macro_mrr = (domain_stats.values.map { |s| s[:mrr] }.sum / domain_stats.length.to_f).round(4)
  macro_ndcg_5 = (domain_stats.values.map { |s| s[:ndcg_at_5] }.sum / domain_stats.length.to_f).round(4)

  # Classification metrics
  tp_count = in_cat.count { |r| r[:classification] == :tp }
  fn_count = in_cat.count { |r| r[:classification] == :fn }
  tn_count = no_match.count { |r| r[:classification] == :tn }
  fp_count = no_match.count { |r| r[:classification] == :fp }
  rejection_rate = (tn_count + fp_count).positive? ? (tn_count.to_f / (tn_count + fp_count)).round(4) : 1.0
  out_of_cat_fp_rate = (tn_count + fp_count).positive? ? (fp_count.to_f / (tn_count + fp_count)).round(4) : 0.0
  in_cat_sensitivity = (tp_count + fn_count).positive? ? (tp_count.to_f / (tp_count + fn_count)).round(4) : 0.0

  puts "\n--------------------------------------------------------------------------------------------------"
  printf "%-22s | %-6s | %-9s | %-9s | %-11s | %-7s | %-7s | %s\n", "Domain", "Cases", "Recall@3", "Prec@3", "SetPrec@3", "MRR", "nDCG@5", "Rejection"
  puts "--------------------------------------------------------------------------------------------------"
  domain_stats.each do |domain, s|
    rej_pct = (s[:tn] + s[:fp]).positive? ? "#{(s[:tn].to_f / (s[:tn] + s[:fp]) * 100).round(1)}%" : "N/A"
    printf "%-22s | %-6d | %-9.4f | %-9.4f | %-11.4f | %-7.4f | %-7.4f | %s\n",
           domain, s[:total], s[:recall_at_3], s[:precision_at_3], s[:result_set_prec_at_3], s[:mrr], s[:ndcg_at_5], rej_pct
  end
  puts "--------------------------------------------------------------------------------------------------"

  puts "\n=== AGGREGATE EVALUATION METRICS (105 QUERIES) ==="
  puts "Total Queries: #{results.length} | In-Catalog: #{in_cat.length} | Out-of-Catalog (No-Match): #{no_match.length}"
  puts "\n--- RANKING METRICS (Defined strictly over in-catalog queries) ---"
  printf "%-28s | %-16s | %-16s\n", "Metric", "Macro-Average", "Micro-Average"
  puts "------------------------------------------------------------------"
  printf "%-28s | %-16.4f | %-16.4f\n", "Recall@3", macro_r_3, micro_r_3
  printf "%-28s | %-16.4f | %-16.4f\n", "Precision@3 (Conventional)", macro_p_3, micro_p_3
  printf "%-28s | %-16.4f | %-16.4f\n", "Result-Set Precision@3", macro_rsp_3, micro_rsp_3
  printf "%-28s | %-16.4f | %-16.4f\n", "Mean Reciprocal Rank (MRR)", macro_mrr, micro_mrr
  printf "%-28s | %-16.4f | %-16.4f\n", "nDCG@5", macro_ndcg_5, micro_ndcg_5
  puts "------------------------------------------------------------------"

  puts "\n--- NO-MATCH CLASSIFICATION METRICS (Explicit counts) ---"
  puts "True Positives (TP):  #{tp_count} (In-catalog queries where target product was retrieved)"
  puts "False Negatives (FN): #{fn_count} (In-catalog queries where target was missed)"
  puts "True Negatives (TN):  #{tn_count} (Out-of-catalog queries with empty results)"
  puts "False Positives (FP): #{fp_count} (Out-of-catalog queries returning unwanted items)"
  printf "Successful Rejection Rate (Specificity): %.2f%%\n", (rejection_rate * 100)
  printf "Out-of-Catalog False-Positive Rate:     %.2f%%\n", (out_of_cat_fp_rate * 100)
  printf "In-Catalog Discovery Rate (Sensitivity): %.2f%%\n", (in_cat_sensitivity * 100)

  puts "\n--- QUERY CLASS BREAKDOWN ---"
  printf "%-22s | %-6s | %-8s | %-8s | %-10s | %-7s | %-7s\n", "Query Class", "Count", "Rec@3", "Prec@3", "SetPrec@3", "MRR", "nDCG@5"
  puts "---------------------------------------------------------------------------------------"
  class_groups.each do |q_class, list|
    c_in = list.reject { |r| r[:is_no_match] }
    if c_in.any?
      avg_r_3 = (c_in.map { |r| r[:recall_at_3] }.compact.sum / c_in.length).round(4)
      avg_p_3 = (c_in.map { |r| r[:precision_at_3] }.compact.sum / c_in.length).round(4)
      avg_rsp_3 = (c_in.map { |r| r[:result_set_prec_at_3] }.compact.sum / c_in.length).round(4)
      avg_mrr = (c_in.map { |r| r[:mrr] }.compact.sum / c_in.length).round(4)
      avg_ndcg = (c_in.map { |r| r[:ndcg_at_5] }.compact.sum / c_in.length).round(4)
      printf "%-22s | %-6d | %-8.4f | %-8.4f | %-10.4f | %-7.4f | %-7.4f\n", q_class, list.length, avg_r_3, avg_p_3, avg_rsp_3, avg_mrr, avg_ndcg
    else
      printf "%-22s | %-6d | %-8s | %-8s | %-10s | %-7s | %-7s (Rejection: 100%%)\n", q_class, list.length, "N/A", "N/A", "N/A", "N/A", "N/A"
    end
  end

  puts "\n--- EXPLICIT AUDIT OF FALSE NEGATIVES / LIMITATIONS ---"
  fn_items = results.select { |r| r[:classification] == :fn }
  if fn_items.empty?
    puts "None! 100% of in-catalog queries retrieved their target products."
  else
    fn_items.each do |fn|
      puts "\nCase: [#{fn[:id]}] Query: \"#{fn[:query]}\" (#{fn[:domain]} / #{fn[:class]})"
      puts "  Expected:  #{fn[:expected_names].join(', ')}"
      puts "  Retrieved: #{fn[:retrieved_names].join(', ').presence || 'None ([])'}"
      puts "  Outcome:   FALSE NEGATIVE (Recall@3: 0.0, MRR: 0.0)"
    end
  end

  puts "\n--- EXPLICIT AUDIT OF FALSE POSITIVES / OVER-RETRIEVAL ---"
  fp_items = results.select { |r| r[:classification] == :fp }
  if fp_items.empty?
    puts "None! 100% of out-of-catalog queries were successfully rejected."
  else
    fp_items.each do |fp|
      puts "\nCase: [#{fp[:id]}] Query: \"#{fp[:query]}\" (#{fp[:domain]} / #{fp[:class]})"
      puts "  Expected:  None ([])"
      puts "  Retrieved: #{fp[:retrieved_names].join(', ')}"
      puts "  Outcome:   FALSE POSITIVE (Failed rejection)"
    end
  end

  puts "\n=========================================================================="
  puts "Execution complete. Rolling back transaction (zero database side-effects)."
  raise ActiveRecord::Rollback
end
