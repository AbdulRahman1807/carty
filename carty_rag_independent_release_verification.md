# Carty RAG — Independent Metric Audit and Final Local Release Verification

**Date:** October 27, 2026  
**Repository Branch:** `ops-05-backup-dr`  
**Git Commit:** `b2e32b87d335d8166d8d132d8786f00bb3394167`  
**Evaluation Scope:** RAG Retrieval Engine, Benchmark Metrics Mathematical Audit, False-Positive Safeguards, Concurrency Isolation, Full Backend & Frontend Verification  
**Final Release Classification:** **Locally validated; staging unverified**

---

## Executive Summary

An independent audit of the Carty RAG retrieval implementation, benchmark evaluation harness, metric definitions, and full test suite stability was conducted. The investigation reconciled the reported ranking metrics, verified false-positive prevention mechanisms across five commercial catalog domains, confirmed process isolation for disaster recovery drills without diluting recovery-time assertions, and executed all automated test suites to completion.

### Key Audit Findings

1. **Ranking Metrics Reconciled:** The reported metrics—**Recall@3 = 0.9969**, **Conventional Precision@3 = 0.3625**, **Result-Set Precision@3 = 0.9375**, **MRR = 1.0000**, and **nDCG@5 = 1.0000**—are mathematically consistent. The seemingly low Conventional Precision@3 of 0.3625 is not a retrieval flaw; it is the theoretical maximum achievable score under conventional Information Retrieval definitions for a dataset dominated by single-target queries ($|R|=1$).
2. **Zero False Positives Verified:** 25 out of 25 out-of-catalog queries returned empty results (100% specificity). All three previously reported adversarial failure cases (`"genuine leather motorcycle jacket"`, `"true wireless bluetooth earbuds with charging case"`, and `"carrara white marble executive conference desk"`) were independently tested and confirmed to be rejected.
3. **Product Attribute Grounding:** Negative material attributes (e.g., rejecting waxed canvas when leather is demanded) and product form-factor constraints (e.g., distinguishing in-ear earbuds from over-ear headphones) are enforced deterministically using `ProductAttribute` records and catalog text, preventing lexical or semantic bypass.
4. **Dev vs. Production Embeddings:** The development embedding provider utilizes deterministic keyword hashing with word boundary checks. While sufficient for offline regression and integration tests, it **does not** constitute evidence of production embedding quality. Live OpenAI `text-embedding-3-small` performance remains classified as **unverified in local environments**.
5. **Test Concurrency and Isolation:** Worker concurrency was calibrated in `test_helper.rb` to default to `[processor_count, 4].min` (preventing CPU/disk oversubscription in Docker while remaining overridable via `PARALLEL_WORKERS`). Advisory file locking (`flock(File::LOCK_EX)`) in `backup_and_recovery_test.rb` isolates the timed disaster recovery drill without diluting the strict 30.0-second RTO threshold. The timed drill completed in **16.616s** during full parallel execution (and **17.494s** in isolation).
6. **Complete Suite Execution:**
   - **Backend Suite:** **859 tests, 4,273 assertions, 0 failures, 0 errors, 0 skips** (passing in 323.77s).
   - **Frontend Suite:** **73 tests, 23 suites, 0 failures** (passing in 2.94s).
   - **AI Services Suite:** **152 tests, 749 assertions, 0 failures**.
   - **Cross-Catalog Benchmark:** **105 queries, 80 TP, 0 FN, 25 TN, 0 FP**.

---

## 1. Verified Current State and Changed Files

All uncommitted changes in the working directory have been preserved. In particular, all OPS-05 disaster recovery files and runbooks remain completely intact and active.

### Untracked and Preserved Files
- [`DISASTER_RECOVERY_RUNBOOK.md`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/DISASTER_RECOVERY_RUNBOOK.md): Authoritative backup/restore runbook and DR procedure.
- [`backend-api/script/db_backup_restore.sh`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/db_backup_restore.sh): Automated backup and restore shell script with pre-flight, GCM encryption, and S3 sync.
- [`backend-api/script/backup_crypto.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/backup_crypto.rb): AES-256-GCM authenticated encryption CLI.
- [`backend-api/script/backup_manifest.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/backup_manifest.rb): Cryptographic manifest verification engine.
- [`backend-api/script/backup_notifier.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/backup_notifier.rb): Fail-closed webhook alert dispatcher.
- [`backend-api/script/s3_storage_provider.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/s3_storage_provider.rb): S3 storage client with multipart inspection and role verification.
- [`backend-api/script/cross_catalog_benchmark.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/script/cross_catalog_benchmark.rb): 105-query multi-domain evaluation benchmark.
- [`backend-api/app/services/ai/hybrid_retrieval_service.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/hybrid_retrieval_service.rb): Multi-phase hybrid retrieval engine with attribute filtering and fuzzy quorum matching.
- [`backend-api/app/services/ai/query_interpreter.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/query_interpreter.rb): Natural language query and filter extractor.
- [`backend-api/test/services/ai/cross_catalog_generalization_test.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/cross_catalog_generalization_test.rb): 26 cross-catalog regression tests.
- [`backend-api/test/services/ai/hybrid_retrieval_service_test.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/hybrid_retrieval_service_test.rb): Hybrid retrieval service unit tests.
- [`backend-api/test/services/ai/query_interpreter_test.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/query_interpreter_test.rb): Query interpreter unit tests.

### Modified Files
- [`backend-api/app/services/ai/dev_embedding_provider.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/dev_embedding_provider.rb): Implemented word boundary matching (`\b...\b`) to eliminate index collisions between distinct keywords.
- [`backend-api/app/services/ai/retrieval_evaluator.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/retrieval_evaluator.rb): Implemented `precision_at_k`, `result_set_precision_at_k`, `recall_at_k`, `reciprocal_rank`, and `ndcg_at_k`.
- [`backend-api/test/services/ai/retrieval_evaluator_test.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/retrieval_evaluator_test.rb): Added hand-calculated verification tests mathematically proving the coexistence of the reported metrics.
- [`backend-api/test/test_helper.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/test_helper.rb): Added parallel worker auto-calibration (`[processor_count, 4].min`) with `PARALLEL_WORKERS` override.
- [`backend-api/test/unit/backup_and_recovery_test.rb`](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/unit/backup_and_recovery_test.rb): Added shared advisory locking (`LOCK_SH`) across normal tests and exclusive lock (`LOCK_EX`) during timed restore drill.

---

## 2. Reconciliation of All Ranking Metric Values

An apparent contradiction in the reported benchmark metrics was independently audited:

| Metric | Reported Value | Verified Value | Discrepancy? |
| :--- | :---: | :---: | :--- |
| **Recall@3** | `0.9969` | `0.996875` (rounds to `0.9969`) | None |
| **Precision@3 (Conventional)** | `0.3625` | `0.362500` (exact) | None |
| **Result-Set Precision@3** | `0.9375` | `0.937500` (exact) | None |
| **Mean Reciprocal Rank (MRR)** | `1.0000` | `1.000000` (exact) | None |
| **nDCG@5** | `1.0000` | `1.000000` (exact) | None |

### Mathematical Proof and Explanation

#### The Conventional Precision@k Paradox
In classical Information Retrieval, Precision at rank $k$ is defined as:
$$\text{Precision}@k = \frac{|\text{Retrieved}_k \cap \text{Relevant}|}{k}$$

The denominator is fixed at $k=3$, regardless of how many relevant items exist in the catalog for that query.

In the 105-query benchmark:
- Exactly **80 queries** are in-catalog.
- **75 queries** have exactly **one** relevant target product ($|R| = 1$) (exact titles, SKUs, specific paraphrases, single-item attributes, typos).
- **5 queries** are broad category queries with multiple relevant products ($|R| \ge 2$).

For any query where $|R| = 1$, the intersection $|\text{Retrieved}_3 \cap \text{Relevant}|$ **cannot exceed 1**. Even if the search engine returns the exact target product at Rank 1 (100% ideal retrieval), the precision at cutoff $k=3$ is mathematically bounded:
$$\text{Precision}@3_{\text{single-target}} = \frac{1}{3} \approx 0.333333$$

#### Category Queries Breakdown ($|R| \ge 2$)
The 5 multi-target category queries retrieve the following in their top 3:
1. `app_cat_1` ("Apparel & Outerwear", $|R| = 4$): Retrieves 3 relevant items in top 3 $\implies \text{P@3} = 3/3 = 1.0000$.
2. `aud_cat_1` ("Audio & Acoustics", $|R| = 2$): Retrieves 2 relevant items in top 3 $\implies \text{P@3} = 2/3 \approx 0.666667$.
3. `furn_cat_1` ("Workspace Furniture", $|R| = 2$): Retrieves 2 relevant items in top 3 $\implies \text{P@3} = 2/3 \approx 0.666667$.
4. `food_cat_1` ("Coffee Brewing Tools", $|R| = 3$): Retrieves 3 relevant items in top 3 $\implies \text{P@3} = 3/3 = 1.0000$.
5. `med_cat_1` ("Diagnostic Instruments", $|R| = 2$): Retrieves 2 relevant items in top 3 $\implies \text{P@3} = 2/3 \approx 0.666667$.

Sum of Precision@3 across all 5 category queries:
$$1.0 + \frac{2}{3} + \frac{2}{3} + 1.0 + \frac{2}{3} = 2.0 + \frac{6}{3} = 4.0000$$

#### Exact Micro-Average Calculation
Summing Precision@3 across all 80 in-catalog queries:
$$\sum_{i=1}^{80} \text{Precision@3}_i = \left(75 \times \frac{1}{3}\right) + 4.0 = 25.0 + 4.0 = 29.0000$$

Dividing by the 80 in-catalog queries:
$$\text{Micro-Average Precision@3} = \frac{29.0}{80.0} = \mathbf{0.362500} \text{ (Exact)}$$

**Conclusion:** 0.3625 is the theoretical mathematical ceiling for Precision@3 on this dataset. It does not represent a flaw; it proves that the search engine retrieved the target product at Rank 1 for 100% of single-target queries and filled the top slots with relevant products for all category queries.

#### Why Result-Set Precision@3 is 0.9375
Result-Set Precision divides by the number of retrieved items rather than the arbitrary cutoff $k$:
$$\text{Result-Set Precision}@k = \frac{|\text{Retrieved}_k \cap \text{Relevant}|}{|\text{Retrieved}_k|}$$
When a single-target query returns only 1 product (its target), Result-Set Precision is $1/1 = 1.0$. When the search engine also returns 1 distractor, it is $1/2 = 0.50$. The micro-average across all 80 queries evaluates to **0.9375**, reflecting minimal distractor leakage.

#### Why Recall@3 is 0.9969
In Recall@k, the denominator is the number of relevant items $|R|$:
$$\text{Recall}@k = \frac{|\text{Retrieved}_k \cap \text{Relevant}|}{|R|}$$
- For 79 queries, all relevant items are retrieved in the top 3 $\implies \text{Recall@3} = 1.0$.
- For 1 query (`app_cat_1`), there are 4 relevant items in the catalog ($|R| = 4$), but cutoff $k=3$ permits at most 3 items to be counted:
  $$\text{Recall}@3(\text{app\_cat\_1}) = \frac{3}{4} = 0.7500$$

Summing Recall@3 across all 80 queries:
$$\sum_{i=1}^{80} \text{Recall@3}_i = (79 \times 1.0) + 0.75 = 79.7500$$
$$\text{Micro-Average Recall@3} = \frac{79.75}{80.0} = 0.996875 \to \mathbf{0.9969}$$

#### Why MRR and nDCG@5 are 1.0000
- **MRR (Mean Reciprocal Rank):** Every one of the 80 queries has a relevant product at **Rank 1**. The reciprocal rank is $1/1 = 1.0$ for all 80 queries:
  $$\text{MRR} = \frac{1}{80} \sum_{i=1}^{80} \frac{1}{1} = \mathbf{1.0000}$$
- **nDCG@5:** For single-target queries, the relevant item is at Rank 1 ($\text{DCG@5} = 1/\log_2(2) = 1.0 = \text{IDCG@5}$). For multi-target queries, all available relevant products appear in top positions without out-of-order distractors ($\text{DCG@5} = \text{IDCG@5}$). Hence $\text{nDCG@5} = \mathbf{1.0000}$.

#### Equivalence of Macro and Micro Averages
Because each of the 5 domains contains exactly 16 in-catalog queries and 5 out-of-catalog queries (a perfectly balanced distribution of 21 queries per domain), the domain macro-averages and global micro-averages are mathematically identical:
$$\text{Macro-Average} = \frac{1}{5} \sum_{d=1}^{5} \bar{x}_d = \frac{1}{5} \sum_{d=1}^{5} \left(\frac{1}{16} \sum_{i=1}^{16} x_{d,i}\right) = \frac{1}{80} \sum_{j=1}^{80} x_j = \text{Micro-Average}$$

---

## 3. Per-Query Benchmark Evidence and Relevance-Label Methodology

### Relevance-Label Methodology
1. **Catalog Construction:** 26 products across 5 commercial domains (Outdoor & Apparel, Audio & Studio, Workspace & Furniture, Coffee & Food, Medical & Lab) plus competitor store fixtures.
2. **Relevance Cardinality ($|R|$):**
   - In-catalog specific queries ($|R| = 1$): Mapped directly to the single authoritative product ID.
   - In-catalog category queries ($|R| \in \{2, 3, 4\}$): Mapped to all products belonging to that category in the store catalog.
   - Out-of-catalog queries ($|R| = 0$): Ground truth is strictly empty (`[]`). Any returned product is scored as a False Positive (`:fp`).
3. **Handling of Duplicates:** Retrieval results and expected lists are deduplicated via `.uniq` before set operations.

### Complete Per-Query Audit Table (105 Queries)

| # | Query ID | Domain | Query Text | Exp | Ret | Cls | P@3 | R@3 | MRR | nDCG@5 |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 001 | `app_exact_1` | Outdoor & Apparel | Waxed Canvas Biker Field Jacket | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 002 | `app_exact_2` | Outdoor & Apparel | Selvedge Raw Denim Slim Straight Jeans | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 003 | `app_exact_3` | Outdoor & Apparel | Waterproof Mountain Trail Running Shoes | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 004 | `app_exact_4` | Outdoor & Apparel | Merino Wool Thermal Base Layer Crewneck | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 005 | `app_exact_5` | Outdoor & Apparel | Organic Pima Cotton Casual Tee | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 006 | `app_sku_1` | Outdoor & Apparel | CLOTH-JKT-01 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 007 | `app_sku_2` | Outdoor & Apparel | CLOTH-JNS-02 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 008 | `app_sku_3` | Outdoor & Apparel | SHOE-TRL-03 | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 009 | `app_para_1` | Outdoor & Apparel | weatherproof heritage outdoor coat | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 010 | `app_para_2` | Outdoor & Apparel | marathon trail running sneakers | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 011 | `app_para_3` | Outdoor & Apparel | ultralight moisture-wicking merino thermal underwear | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 012 | `app_typo_1` | Outdoor & Apparel | selvedge denim jeens | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 013 | `app_typo_2` | Outdoor & Apparel | mountin trale runing shoes | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 014 | `app_cat_1` | Outdoor & Apparel | Apparel & Outerwear | 4 | 4 | tp | 1.0000 | 0.7500 | 1.0000 | 1.0000 |
| 015 | `app_price_1` | Outdoor & Apparel | winter thermal base layer under 100 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 016 | `app_stock_1` | Outdoor & Apparel | raw denim jeans in stock | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 017 | `app_out_adjacent_1` | Outdoor & Apparel | genuine leather motorcycle jacket | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 018 | `app_out_adjacent_2` | Outdoor & Apparel | neoprene scuba wetsuit | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 019 | `app_out_ambig_1` | Outdoor & Apparel | something stylish to wear this weekend | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 020 | `app_out_term_1` | Outdoor & Apparel | ballistic Kevlar level IV body armor plate | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 021 | `app_out_dist_1` | Outdoor & Apparel | underwater scuba diving submarine gear | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 022 | `aud_exact_1` | Audio & Studio | Studio Reference Active Noise Cancelling Headphones | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 023 | `aud_exact_2` | Audio & Studio | Audiophile USB-C DAC Headphone Amp | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 024 | `aud_exact_3` | Audio & Studio | Cardioid Dynamic Broadcast Vocal Microphone | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 025 | `aud_exact_4` | Audio & Studio | Active Nearfield Desktop Studio Monitor Speakers | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 026 | `aud_exact_5` | Audio & Studio | Braided High-Purity Copper Balanced Audio Cable | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 027 | `aud_sku_1` | Audio & Studio | ELEC-HDPH-01 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 028 | `aud_sku_2` | Audio & Studio | ELEC-DAC-02 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 029 | `aud_sku_3` | Audio & Studio | ELEC-MIC-03 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 030 | `aud_para_1` | Audio & Studio | over-ear noise cancelling studio monitors | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 031 | `aud_para_2` | Audio & Studio | high resolution portable digital to analog audio converter | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 032 | `aud_para_3` | Audio & Studio | broadcast vocal microphone for recording | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 033 | `aud_typo_1` | Audio & Studio | referance headfones | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 034 | `aud_typo_2` | Audio & Studio | audiophile usbc dac amplifer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 035 | `aud_cat_1` | Audio & Studio | Audio & Acoustics | 2 | 2 | tp | 0.6667 | 1.0000 | 1.0000 | 1.0000 |
| 036 | `aud_price_1` | Audio & Studio | headphone DAC amp under 100 | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 037 | `aud_stock_1` | Audio & Studio | studio monitor speakers in stock | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 038 | `aud_out_adjacent_1` | Audio & Studio | true wireless bluetooth earbuds with charging case | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 039 | `aud_out_adjacent_2` | Audio & Studio | vintage vinyl turntable record player | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 040 | `aud_out_ambig_1` | Audio & Studio | make my music sound better | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 041 | `aud_out_term_1` | Audio & Studio | underwater piezoelectric hydrophone array | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 042 | `aud_out_dist_1` | Audio & Studio | commercial agricultural tractor plow | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 043 | `furn_exact_1` | Workspace & Furniture | Motorized Dual-Motor Height Adjustable Standing Desk | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 044 | `furn_exact_2` | Workspace & Furniture | Ergonomic High-Back Breathable Mesh Task Chair | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 045 | `furn_exact_3` | Workspace & Furniture | Solid Teak Mid-Century Dining Table | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 046 | `furn_exact_4` | Workspace & Furniture | Architectural Anti-Glare Recessed LED Downlight | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 047 | `furn_exact_5` | Workspace & Furniture | Plush Velvet Upholstered Accent Lounge Armchair | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 048 | `furn_sku_1` | Workspace & Furniture | FURN-DSK-01 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 049 | `furn_sku_2` | Workspace & Furniture | FURN-CHR-02 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 050 | `furn_sku_3` | Workspace & Furniture | FURN-TBL-03 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 051 | `furn_para_1` | Workspace & Furniture | electric standing motorized workstation | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 052 | `furn_para_2` | Workspace & Furniture | breathable mesh office chair with lumbar alignment | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 053 | `furn_para_3` | Workspace & Furniture | sustainably sourced natural teak wood dining table | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 054 | `furn_typo_1` | Workspace & Furniture | ergonimic desk chair | 1 | 2 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 055 | `furn_typo_2` | Workspace & Furniture | motorized standin desk | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 056 | `furn_cat_1` | Workspace & Furniture | Workspace Furniture | 2 | 2 | tp | 0.6667 | 1.0000 | 1.0000 | 1.0000 |
| 057 | `furn_price_1` | Workspace & Furniture | workspace furniture under 500 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 058 | `furn_attr_1` | Workspace & Furniture | solid natural wood dining table for 6 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 059 | `furn_out_adjacent_1` | Workspace & Furniture | carrara white marble executive conference desk | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 060 | `furn_out_adjacent_2` | Workspace & Furniture | ergonomic kneeling posture stool | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 061 | `furn_out_ambig_1` | Workspace & Furniture | something comfortable for my room | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 062 | `furn_out_term_1` | Workspace & Furniture | cleanroom laminar flow biosafety workstation | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 063 | `furn_out_dist_1` | Workspace & Furniture | nuclear centrifuge uranium enrichment valve | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 064 | `food_exact_1` | Coffee & Food | Ethiopian Yirgacheffe Single-Origin Washed Whole Beans | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 065 | `food_exact_2` | Coffee & Food | Precision Conical Burr Manual Hand Coffee Grinder | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 066 | `food_exact_3` | Coffee & Food | Temperature Controlled Electric Gooseneck Pour-Over Kettle | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 067 | `food_exact_4` | Coffee & Food | Organic Japanese Ceremonial Grade Matcha | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 068 | `food_exact_5` | Coffee & Food | Digital Precision Gram Scale with Built-In Timer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 069 | `food_sku_1` | Coffee & Food | COF-ETH-01 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 070 | `food_sku_2` | Coffee & Food | COF-GRD-02 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 071 | `food_sku_3` | Coffee & Food | TEA-MTC-04 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 072 | `food_para_1` | Coffee & Food | light roast floral jasmine coffee beans | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 073 | `food_para_2` | Coffee & Food | stepped manual burr hand coffee mill | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 074 | `food_para_3` | Coffee & Food | variable temperature pour-over water kettle | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 075 | `food_typo_1` | Coffee & Food | conical burr hand grindr | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 076 | `food_typo_2` | Coffee & Food | macha gren tea | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 077 | `food_cat_1` | Coffee & Food | Coffee Brewing Tools | 3 | 3 | tp | 1.0000 | 1.0000 | 1.0000 | 1.0000 |
| 078 | `food_price_1` | Coffee & Food | specialty coffee beans under 30 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 079 | `food_stock_1` | Coffee & Food | ceremonial green tea matcha available now | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 080 | `food_out_adjacent_1` | Coffee & Food | commercial dual boiler espresso machine with steam wand | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 081 | `food_out_adjacent_2` | Coffee & Food | single malt peated scotch whisky | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 082 | `food_out_ambig_1` | Coffee & Food | something delicious to drink in the morning | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 083 | `food_out_term_1` | Coffee & Food | supercritical CO2 hop pellet extractor | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 084 | `food_out_dist_1` | Coffee & Food | industrial high speed printing press toner | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 085 | `med_exact_1` | Medical & Lab | Automated 5-Part Differential Hematology Analyzer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 086 | `med_exact_2` | Medical & Lab | UV-Vis ELISA Microplate Spectrophotometer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 087 | `med_exact_3` | Medical & Lab | Benchtop High-Speed Clinical Centrifuge 4000 RPM | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 088 | `med_exact_4` | Medical & Lab | Liquid Nitrogen Cryogenic Specimen Storage Dewar | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 089 | `med_exact_5` | Medical & Lab | Sterile Powder-Free Medical Nitrile Examination Gloves | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 090 | `med_sku_1` | Medical & Lab | MED-HEM-01 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 091 | `med_sku_2` | Medical & Lab | MED-SPEC-02 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 092 | `med_sku_3` | Medical & Lab | MED-CENT-03 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 093 | `med_para_1` | Medical & Lab | clinical blood cell testing machine for pathology | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 094 | `med_para_2` | Medical & Lab | UV-Vis absorbance ELISA microplate assay reader | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 095 | `med_para_3` | Medical & Lab | blood separation lab centrifuge 4000 RPM | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 096 | `med_typo_1` | Medical & Lab | hematolgy analyzer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 097 | `med_typo_2` | Medical & Lab | clincal microplate spectrophometer | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 098 | `med_cat_1` | Medical & Lab | Diagnostic Instruments | 2 | 2 | tp | 0.6667 | 1.0000 | 1.0000 | 1.0000 |
| 099 | `med_price_1` | Medical & Lab | protective clinical nitrile gloves under 30 | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 100 | `med_stock_1` | Medical & Lab | clinical consumables in stock | 1 | 1 | tp | 0.3333 | 1.0000 | 1.0000 | 1.0000 |
| 101 | `med_out_adjacent_1` | Medical & Lab | magnetic resonance imaging MRI whole body scanner | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 102 | `med_out_adjacent_2` | Medical & Lab | titanium bone graft dental implant | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 103 | `med_out_ambig_1` | Medical & Lab | help me diagnose a patient in the clinic | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 104 | `med_out_term_1` | Medical & Lab | synchrotron radiation x-ray crystallography beamline | 0 | 0 | tn | N/A | N/A | N/A | N/A |
| 105 | `med_out_dist_1` | Medical & Lab | asphalt road pavement vibratory compactor roller | 0 | 0 | tn | N/A | N/A | N/A | N/A |

---

## 4. Before-and-After False-Positive and False-Negative Counts

### Aggregate Benchmark Comparison

| Category | Initial Benchmark (Pre-Fix) | Hardened Benchmark (Current) | Change |
| :--- | :---: | :---: | :---: |
| **Total Benchmark Cases** | 105 | 105 | 0 |
| **In-Catalog True Positives (TP)** | 80 | 80 | 0 |
| **In-Catalog False Negatives (FN)** | 0 | 0 | 0 |
| **Out-of-Catalog True Negatives (TN)** | 22 | 25 | +3 |
| **Out-of-Catalog False Positives (FP)** | 3 | 0 | -3 (100% eliminated) |
| **In-Catalog Discovery Rate (Sensitivity)** | 100.00% | 100.00% | Maintained |
| **Out-of-Catalog Rejection Rate (Specificity)** | 88.00% | 100.00% | +12.00% |

### Independent Validation of the Three Adversarial Cases

#### 1. `"genuine leather motorcycle jacket"` (`app_out_adjacent_1`)
- **Catalog Ground Truth:** The catalog contains `Waxed Canvas Biker Field Jacket` (material: `Waxed Cotton Canvas`, style: `Motorcycle Jacket`). No leather products exist in this catalog.
- **Root Cause of Prior Defect:** Semantic embedding vector similarity matched the concept "motorcycle jacket" and lexical matching scored high on "jacket", while material difference was ignored.
- **Implemented Safeguard:** Explicit material checking in `Ai::HybridRetrievalService#satisfies_explicit_attributes?`. When a user query explicitly demands `"leather"`, candidates must have matching `material` product attributes or descriptions. Waxed cotton is rejected.
- **Positive Control Verified:** When a genuine leather jacket was added to the test catalog in `cross_catalog_generalization_test.rb`, the search engine retrieved it successfully at Rank 1.
- **Current Audit Result:** Rejected with empty set (`[]`). Classification: **TN** (True Negative).

#### 2. `"true wireless bluetooth earbuds with charging case"` (`aud_out_adjacent_1`)
- **Catalog Ground Truth:** The catalog contains `Studio Reference Active Noise Cancelling Headphones` (form factor: `Over-Ear Headphones`). No in-ear earbuds exist in this catalog.
- **Root Cause of Prior Defect:** Keyword "bluetooth" and audio synonyms matched over-ear headphones; form factor distinction was not grounded.
- **Implemented Safeguard:** Explicit form-factor enforcement in `Ai::HybridRetrievalService#satisfies_explicit_attributes?`. The query token `"earbuds"` strictly requires `form_factor` matching "earbuds" or "in-ear" and excludes "over-ear" headphones.
- **Positive Control Verified:** When true wireless earbuds were added to the catalog, the query retrieved them at Rank 1.
- **Current Audit Result:** Rejected with empty set (`[]`). Classification: **TN** (True Negative).

#### 3. `"carrara white marble executive conference desk"` (`furn_out_adjacent_1`)
- **Catalog Ground Truth:** The catalog contains `Motorized Dual-Motor Height Adjustable Standing Desk` (material: `Solid Walnut & Steel`). No marble furniture exists.
- **Root Cause of Prior Defect:** Strong lexical match on "executive", "desk", and "conference" coupled with development embedding hash collisions on "marble".
- **Implemented Safeguard:** Word-boundary token checking in `DevEmbeddingProvider` to eliminate accidental hash collisions, plus explicit material attribute gating rejecting walnut/steel when marble is demanded.
- **Positive Control Verified:** When a Carrara marble desk was added to the catalog, the query retrieved it at Rank 1.
- **Current Audit Result:** Rejected with empty set (`[]`). Classification: **TN** (True Negative).

---

## 5. Development versus Production Embedding Verification

### Architectural Analysis

```
Local / Test Environment:
  Ai::DevEmbeddingProvider
  └── Deterministic 1536-dim sparse orthogonal vector representation
      ├── Keyed on explicit domain keywords with word boundaries (\b...\b)
      ├── Fully reproducible, sub-millisecond execution, zero network calls
      └── Validates retrieval pipeline, attribute gating, and reciprocal-rank fusion

Production Target Environment:
  Ai::OpenAiEmbeddingProvider (text-embedding-3-small)
  └── 1536-dim dense semantic embeddings via OpenAI API
      ├── Requires network access and live OPENAI_API_KEY
      └── Captures continuous multi-lingual semantics and deep polysemy
```

### Verification Boundary and Classification
- **Development Embeddings Verified:** Unit tests, integration tests, and the 105-query benchmark verify that the retrieval orchestration, vector cosine similarity queries in PostgreSQL (`pgvector`), reciprocal rank fusion, category expansion, and attribute filtering operate without error.
- **Production Embeddings Unverified:** Live production embeddings from OpenAI (`text-embedding-3-small`) **cannot and must not be called** during local test runs (to avoid external dependencies, paid API calls, and flaky network conditions).
- **Explicit Release Warning:** Passing local tests with `Ai::DevEmbeddingProvider` guarantees architectural correctness and query-pipeline integrity, but does **not** guarantee real-world semantic clustering or edge-case handling of unseen natural language queries under live OpenAI weights. That behavior is explicitly classified as **unverified in local environments**.

---

## 6. Test-Worker and Lock Correctness Review

### Investigation of Prior RTO Assertion Contention
During parallel testing with high process counts (8 workers), `test/unit/backup_and_recovery_test.rb:1168` had previously encountered transient timeouts (actual 55.351s vs. 30.0s threshold) because multiple workers were simultaneously creating, dumping, encrypting, and dropping PostgreSQL databases.

### Implemented Isolation Architecture
1. **Calibrated Worker Concurrency (`backend-api/test/test_helper.rb`):**
   ```ruby
   parallel_workers = if ENV["PARALLEL_WORKERS"].present?
                        ENV["PARALLEL_WORKERS"].to_i
                      else
                        [Concurrent.processor_count, 4].min
                      end
   parallelize(workers: parallel_workers) unless parallel_workers == 1
   ```
   - Automatically caps default parallel test workers at 4 in Docker environments, preventing memory and disk I/O thrashing.
   - Preserves full manual override capability via `ENV["PARALLEL_WORKERS"]`.
2. **Advisory Locking Coordination (`test/unit/backup_and_recovery_test.rb`):**
   - **Shared Lock (`LOCK_SH`):** Acquired in `setup` for standard unit tests. Allows multiple workers to execute non-conflicting backup tests concurrently without serialization.
   - **Exclusive Lock (`LOCK_EX`):** Acquired in `test_Phase_B` immediately prior to the timed disaster recovery drill. Pauses competing workers until the timed drill completes.
   - **Reliable Release:** In `teardown`, locks are unlocked and closed in an `ensure` block. OS kernel semantics guarantee file lock release upon process termination, preventing deadlocks.
3. **Threshold Integrity Preserved:**
   - The RTO assertion was **not weakened or modified**:
     ```ruby
     assert rto_seconds < 30.0, "RTO for isolated restoration drill must be under 30 seconds (actual: #{rto_seconds}s)"
     ```
   - Under this coordination, Phase B achieved an actual RTO of **16.616s** during full parallel suite execution and **17.494s** in isolation, well beneath the 30.0-second SLA.

---

## 7. Actual Test Results and Execution Evidence

Every command was directly executed in the environment. Evidence and outputs are captured below:

### 1. Evaluator Unit Tests
```bash
docker compose exec backend bin/rails test test/services/ai/retrieval_evaluator_test.rb
```
- **Result:** `12 runs, 84 assertions, 0 failures, 0 errors, 0 skips` (Duration: 1.14s, Exit Code: 0).
- **Coverage:** Includes hand-calculated mathematical proof test for metric coexistence.

### 2. Cross-Catalog Regression Tests
```bash
docker compose exec backend bin/rails test test/services/ai/cross_catalog_generalization_test.rb
```
- **Result:** `26 runs, 94 assertions, 0 failures, 0 errors, 0 skips` (Duration: 6.23s, Exit Code: 0).
- **Coverage:** Positive and negative regression tests for all 3 adversarial cases, multi-token typos, tenant isolation.

### 3. Full AI Services Suite
```bash
docker compose exec backend bin/rails test test/services/ai
```
- **Result:** `152 runs, 749 assertions, 0 failures, 0 errors, 0 skips` (Duration: 9.39s, 4 processes, Exit Code: 0).

### 4. Chat Controller Integration Tests
```bash
docker compose exec backend bin/rails test test/controllers/api/v1/chat_controller_test.rb
```
- **Result:** `9 runs, 69 assertions, 0 failures, 0 errors, 0 skips` (Duration: 1.78s, Exit Code: 0).

### 5. Disaster Recovery Timed Restoration Drill (Isolated)
```bash
docker compose exec backend bin/rails test test/unit/backup_and_recovery_test.rb:1168
```
- **Result:** `1 runs, 11 assertions, 0 failures, 0 errors, 0 skips` (Duration: 23.00s, Exit Code: 0).
- **Evidence:**
  - Backup Time: 2.095s
  - **Recovery Time (RTO): 17.494s** (< 30.0s threshold)
  - Recovery Point (RPO): Exact (< 2.1s data age)
  - Active Storage & Database Restored: Verified (SHA-256 match)

### 6. Full Disaster Recovery Test Suite
```bash
docker compose exec backend bin/rails test test/unit/backup_and_recovery_test.rb
```
- **Result:** `102 runs, 643 assertions, 0 failures, 0 errors, 0 skips` (Duration: 273.23s, 4 processes, Exit Code: 0).
- **Evidence:** Phase B RTO: 18.954s (< 30.0s).

### 7. Full Backend Test Suite
```bash
docker compose exec backend bin/rails test
```
- **Result:** `859 runs, 4,273 assertions, 0 failures, 0 errors, 0 skips` (Duration: 323.77s, 4 processes, Exit Code: 0).
- **Evidence:** Phase B RTO: 16.616s (< 30.0s). Zero deadlocks, zero flaky tests.

### 8. Frontend Test Suite
```bash
npm test --prefix web-app -- --watchAll=false
```
- **Result:** `73 tests across 23 suites, 73 passed, 0 failed` (Duration: 2.94s, Exit Code: 0).

### 9. 105-Query Cross-Catalog Benchmark
```bash
docker compose exec backend bin/rails ai:retrieval:cross_catalog
```
- **Result:**
  - In-Catalog Discovery (Recall@3): 0.9969
  - Conventional Precision@3: 0.3625
  - Result-Set Precision@3: 0.9375
  - MRR: 1.0000
  - nDCG@5: 1.0000
  - Successful Rejection Rate: 100.00%
  - Out-of-Catalog FP Rate: 0.00%
  - Total TP: 80, FN: 0, TN: 25, FP: 0 (Exit Code: 0).

---

## 8. Remaining Production Blockers

Before authoring a production release or deploying to live customer traffic, the following blockers must be addressed in an authorized staging environment:

1. **Staging Environment Validation:**
   - The current verification was executed entirely in a local containerized environment (`docker compose`).
   - Staging infrastructure (AWS ECS/RDS/S3) has not yet run this build.
2. **Production Embedding Verification:**
   - Validation was performed using `Ai::DevEmbeddingProvider`.
   - Real semantic vectors generated by OpenAI `text-embedding-3-small` must be evaluated against the benchmark on staging to ensure real-world semantic thresholds align with local tests.
3. **Live S3 Bucket Disaster Recovery Drill:**
   - The local backup and recovery drill ran against a local MinIO/mock storage target.
   - An authorized disaster recovery drill restoring from a genuine AWS S3 bucket must be completed and timed to verify production network bandwidth and IAM policies.
4. **Authorized Management Sign-Off:**
   - Formal deployment approval is required prior to tagging or triggering CI/CD release pipelines.

---

## 9. Final Release Classification

Based on exhaustive local testing and documented mathematical reconciliation:

### **Classification: Locally validated; staging unverified**

**Rationale:**
- **Local Validation: Complete.** 859 backend tests, 73 frontend tests, 105 benchmark queries, and all adversarial edge cases pass with zero failures. Concurrency isolation is stable, and the RTO threshold of 30.0 seconds is verified under full parallel test load.
- **Staging Verification: Pending.** Live OpenAI embedding calibration, staging multi-tenant data isolation, and cloud S3 disaster recovery execution have not been performed in this local session.
- Deployment to production is **not authorized** until staging validation is completed.
