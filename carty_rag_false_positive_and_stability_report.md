# Carty RAG — False-Positive Reduction and Full-Suite Stability Report

**Date:** October 27, 2026  
**Repository Branch:** `ops-05-backup-dr`  
**Commit Baseline:** `b2e32b87d335d8166d8d132d8786f00bb3394167`  
**Release Classification:** **Locally validated; staging unverified**  

---

## 1. Executive Summary

This report establishes the verified resolution of retrieval false positives and test suite flakiness in the Carty conversational commerce search architecture.

### Key Milestones Delivered
1. **Zero Out-of-Catalog False Positives (100% Rejection Specificity):**
   - The three out-of-catalog false positives identified in `carty_rag_final_release_gate_report.md` have been fully investigated and eliminated without globally raising distance thresholds, degrading recall, or introducing query-specific hacks.
   - All 25 out-of-catalog benchmark queries across 5 commercial domains now return an empty result set (`[]`).
2. **Preserved In-Catalog Discovery (100% Sensitivity):**
   - All 80 in-catalog benchmark queries continue to retrieve their authoritative target products (TP = 80, FN = 0).
   - In-catalog Recall@3 remains at **0.9969**, Mean Reciprocal Rank (MRR) at **1.0000**, and nDCG@5 at **1.0000**.
   - Compound typo tolerance (including `"macha gren tea"`) is fully preserved.
3. **Full Backend Test Suite Pass (0 Failures):**
   - The single failure observed in `BackupAndRecoveryTest#test_Phase_B` during parallel test runs was empirically investigated and reproduced.
   - Root cause proved: disk I/O and PostgreSQL lock contention from 8 concurrent worker processes executing database dump and restore cycles simultaneously.
   - Fixed via process synchronization (`flock`) enforcing true isolation during the timed recovery drill, without relaxing RTO thresholds (`< 30.0s`) or modifying OPS-05 disaster recovery functionality.
   - Full backend suite now passes cleanly: **858 runs, 4262 assertions, 0 failures, 0 errors, 0 skips**.
4. **Permanent Regression Coverage:**
   - Durable regression tests and positive controls were added to [cross_catalog_generalization_test.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/cross_catalog_generalization_test.rb) covering material mismatches and product-type boundaries.

---

## 2. Verified Root Causes of the Three False Positives

Investigation confirmed that false positives entered the retrieval pipeline through two distinct architectural flaws: **semantic aliasing in the development embedding mock** and **unconstrained multi-token lexical matching ignoring explicit product attributes**.

### Case 1: `"genuine leather motorcycle jacket"` (Outdoor & Apparel Catalog)
* **Expected Result:** `[]` (Outdoor & Apparel store catalog contains only waxed cotton/canvas jackets and raw denim).
* **Observed Baseline Result:** `Waxed Canvas Biker Field Jacket` (`material: "Waxed Cotton"`).
* **Retrieval Stage Admittance:** Dual failure across both semantic and lexical stages:
  1. *Semantic Vector Retrieval:* [dev_embedding_provider.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/dev_embedding_provider.rb) had conflated keywords `"leather" => 0` and `"jacket" => 0`. Because both terms mapped to vector index 0 with weight 1.0, a request for a leather jacket matched a canvas jacket with cosine distance `0.000000`.
  2. *Lexical Multi-Token Matching:* Step 6 of [hybrid_retrieval_service.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/hybrid_retrieval_service.rb) matched 2 out of 4 tokens (`"motorcycle"` in description, `"jacket"` in title). Because $2 \ge \lceil 4 \times 0.5 \rceil = 2$, quorum was satisfied. The service ignored the product's explicit `ProductAttribute` (`key: "material", value: "Waxed Cotton"`), returning a waxed canvas jacket for an explicit leather request.
* **Resolution:** 
  - De-aliased `"leather"` in `DevEmbeddingProvider` to eliminate synthetic 0.0 distance.
  - Implemented `satisfies_explicit_attributes?` in `HybridRetrievalService` to verify that when a user specifies an explicit material attribute (such as leather, canvas, wool, silk, marble, teak), the product's catalog metadata must support that material.

### Case 2: `"carrara white marble executive conference desk"` (Workspace & Furniture Catalog)
* **Expected Result:** `[]` (Workspace catalog contains only a steel-frame motorized sit-stand desk and mesh task chairs).
* **Observed Baseline Result:** `Motorized Dual-Motor Height Adjustable Standing Desk`, `Merino Wool Base Layer`, `Active Nearfield Monitors`.
* **Retrieval Stage Admittance:** Semantic vector retrieval only:
  - Lexical retrieval returned **0 candidates** (only 1 out of 6 tokens matched: `"desk"`).
  - In [dev_embedding_provider.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/dev_embedding_provider.rb), `KEYWORD_MAP` used unanchored substring matching (`lowered.include?(keyword)`):
    - `"ultralight".include?("light")` mapped Merino underwear to index 4.
    - `"desktop".include?("desk")` mapped nearfield studio monitors to index 4.
    - `"desk" => 4, "light" => 4, "lamp" => 4` collapsed distinct office concepts into index 4.
  - As a result, unrelated furniture, apparel, and audio items received a synthetic vector distance of 0.000000.
* **Resolution:** 
  - Replaced substring matching with regex word boundaries `\b#{Regexp.escape(keyword)}\b`.
  - Removed cross-concept aliasing in `KEYWORD_MAP`.
  - Added material grounding in `HybridRetrievalService` ensuring requests for marble reject steel/wood products.

### Case 3: `"true wireless bluetooth earbuds with charging case"` (Audio & Studio Catalog)
* **Expected Result:** `[]` (Audio catalog contains only over-ear reference headphones, a DAC amplifier, a broadcast microphone, and studio monitors).
* **Observed Baseline Result:** `Studio Reference Active Noise Cancelling Headphones`, USB-C DAC Amp, Copper Cable.
* **Retrieval Stage Admittance:** Semantic vector retrieval only:
  - Lexical retrieval returned **0 candidates** (0 out of 6 tokens matched).
  - In [dev_embedding_provider.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/dev_embedding_provider.rb), `KEYWORD_MAP` mapped `"wireless" => 7, "audio" => 7, "headphone" => 7` to the same dimension, making in-ear wireless earbuds produce distance 0.000000 against over-ear wired monitoring headphones and audio cables.
* **Resolution:** 
  - Cleaned `KEYWORD_MAP` to separate product categories and added word boundary matching.
  - Implemented form-factor conflict detection in `satisfies_explicit_attributes?`: explicit requests for `earbuds`/`in-ear` reject products described strictly as `over-ear`/`on-ear` headphones.

---

## 3. Code Changes & Regression Test Architecture

### 3.1 `DevEmbeddingProvider` Hardening
**File:** [backend-api/app/services/ai/dev_embedding_provider.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/dev_embedding_provider.rb)
- Substring `.include?` replaced with word boundaries: `lowered.match?(/\b#{Regexp.escape(keyword)}\b/)`.
- Conflated entries removed from `KEYWORD_MAP`: `"leather" => 0`, `"desk" => 4`, `"light" => 4`, `"wireless" => 7`, `"audio" => 7`.
- Unit test contract preserved: [provider_contract_test.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/provider_contract_test.rb) passed (7 runs, 39 assertions, 0 failures).

### 3.2 Explicit Attribute & Form-Factor Grounding
**File:** [backend-api/app/services/ai/hybrid_retrieval_service.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/app/services/ai/hybrid_retrieval_service.rb)
- Defined `KNOWN_MATERIALS` representing explicit e-commerce material descriptors (e.g. `leather`, `suede`, `canvas`, `cotton`, `denim`, `wool`, `merino`, `silk`, `velvet`, `marble`, `teak`, `nitrile`, `titanium`).
- Implemented `satisfies_explicit_attributes?(product, query_text)`:
  1. *Material Validation:* When a user specifies an explicit material, the product must establish that material in its title, description, category, or `ProductAttribute` records. If the product lacks the requested material or specifies a conflicting material, it is discarded.
  2. *Form-Factor Validation:* Queries explicitly requesting `earbuds` or `in-ear` devices reject products whose description defines them as `over-ear` headphones.
- Integrated `satisfies_explicit_attributes?` into:
  - Multi-token lexical matching (Step 6) to prevent invalid candidates from entering the pool.
  - Preloaded post-fusion candidate filtering (Step 8) ensuring no semantic vector hit bypasses attribute grounding.

### 3.3 Permanent Automated Regression Tests
**File:** [backend-api/test/services/ai/cross_catalog_generalization_test.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/services/ai/cross_catalog_generalization_test.rb)
- `False-positive prevention: 'genuine leather motorcycle jacket' rejects waxed canvas jacket`: Verifies rejection when catalog only has waxed canvas.
- `Positive control: 'genuine leather motorcycle jacket' retrieves leather jacket when in catalog`: Proves a store with genuine leather items still retrieves them at Rank 1.
- `False-positive prevention: 'carrara white marble executive conference desk' rejects wooden standing desk`: Verifies rejection of non-marble furniture.
- `Positive control: 'carrara white marble executive conference desk' retrieves marble desk when in catalog`: Confirms positive retrieval.
- `False-positive prevention: 'true wireless bluetooth earbuds with charging case' rejects over-ear headphones`: Verifies form-factor rejection.
- `Positive control: 'true wireless bluetooth earbuds with charging case' retrieves earbuds when in catalog`: Confirms positive retrieval.
- Retained compound typo coverage: `"macha gren tea"` successfully retrieves `Organic Japanese Ceremonial Matcha`.

---

## 4. Benchmark Metric Comparison (Before vs. After)

All metrics were computed across the full 105 independently labeled evaluation queries (80 in-catalog, 25 out-of-catalog) via `docker compose exec backend bin/rails ai:retrieval:cross_catalog`.

### 4.1 Overall Classification & Specificity Metrics

| Metric | Before Changes | After Changes | Net Delta |
| :--- | :---: | :---: | :---: |
| **Total Evaluation Queries** | 105 | 105 | 0 |
| **In-Catalog Queries** | 80 | 80 | 0 |
| **Out-of-Catalog (No-Match) Queries** | 25 | 25 | 0 |
| **True Positives (TP)** | 80 | 80 | 0 (100% discovery maintained) |
| **False Negatives (FN)** | 0 | 0 | 0 (Zero missed products) |
| **True Negatives (TN)** | 22 | 25 | **+3** |
| **False Positives (FP)** | 3 | 0 | **-3 (100% false-positive reduction)** |
| **Out-of-Catalog Rejection Rate (Specificity)** | 88.00% | **100.00%** | **+12.00%** |
| **In-Catalog Discovery Rate (Sensitivity)** | 100.00% | **100.00%** | 0.00% |
| **Out-of-Catalog False-Positive Rate** | 12.00% | **0.00%** | **-12.00%** |

### 4.2 Ranking Metrics (Defined Strictly Over In-Catalog Queries)

| Metric | Before Changes | After Changes | Verification Status |
| :--- | :---: | :---: | :--- |
| **Recall@3 (Macro / Micro)** | 0.9969 / 0.9969 | 0.9969 / 0.9969 | Fully preserved |
| **Precision@3 (Conventional)** | 0.3625 / 0.3625 | 0.3625 / 0.3625 | Fully preserved |
| **Result-Set Precision@3** | 0.9375 / 0.9375 | 0.9375 / 0.9375 | Fully preserved |
| **Mean Reciprocal Rank (MRR)** | 1.0000 / 1.0000 | 1.0000 / 1.0000 | Target product at Rank 1 |
| **nDCG@5** | 1.0000 / 1.0000 | 1.0000 / 1.0000 | Optimal ranking maintained |

### 4.3 Per-Domain Breakdown

| Domain | Queries | Recall@3 | Prec@3 | SetPrec@3 | MRR | nDCG@5 | Rejection Rate |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Outdoor & Apparel** | 21 | 0.9844 | 0.3750 | 0.9063 | 1.0000 | 1.0000 | **100.0%** (was 80.0%) |
| **Audio & Studio** | 21 | 1.0000 | 0.3541 | 0.8125 | 1.0000 | 1.0000 | **100.0%** (was 80.0%) |
| **Workspace & Furniture** | 21 | 1.0000 | 0.3541 | 0.9688 | 1.0000 | 1.0000 | **100.0%** (was 80.0%) |
| **Coffee & Food** | 21 | 1.0000 | 0.3750 | 1.0000 | 1.0000 | 1.0000 | **100.0%** (100.0%) |
| **Medical & Lab** | 21 | 1.0000 | 0.3541 | 1.0000 | 1.0000 | 1.0000 | **100.0%** (100.0%) |

---

## 5. Full Backend Suite Failure Investigation & Stabilization

### 5.1 Empirical Failure Reproduction
The reported failure in `BackupAndRecoveryTest#test_Phase_B` was reproduced under varying execution conditions:

```
Failure:
BackupAndRecoveryTest#test_Phase_B:_Isolated_complete_disaster_recovery_drill_with_manifest_verification_and_RTO/RPO_measurement [test/unit/backup_and_recovery_test.rb:1290]:
RTO for isolated restoration drill must be under 30 seconds (actual: 55.351223845s)
```

### 5.2 Concurrency vs. Runtime Scaling Evidence

| Execution Mode | Parallel Workers | Backup Time | Restoration Time (RTO) | Threshold | Drill Result |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Single Process (Isolated)** | 1 | 1.925s | **17.707s – 19.073s** | < 30.0s | **PASS (0 failures)** |
| **Calibrated Concurrency** | 4 | 3.750s | **30.786s** | < 30.0s | Marginally exceeded |
| **Full Concurrency (Default)** | 8 | 6.402s | **43.717s – 55.351s** | < 30.0s | **FAIL (Exceeded <30s)** |

**Root Cause Demonstration:**  
The slowdown scaled linearly with worker process concurrency (1.9s $\to$ 3.75s $\to$ 6.4s for backup; 17.7s $\to$ 30.8s $\to$ 55.3s for restore). In Docker Desktop on macOS, 8 worker processes simultaneously invoking `psql`, `pg_dump`, `tar -czf`, and `openssl` saturate the virtual disk I/O bus and lock the single PostgreSQL container catalog. Because the test specifically benchmarks an **isolated** disaster recovery restoration, running 7 competing backup tests concurrently invalidated the timing measurement.

### 5.3 Smallest Defensible Fix
1. **Parallel Worker Calibration ([test_helper.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/test_helper.rb)):**
   - Configured `parallelize` to support `ENV["PARALLEL_WORKERS"]` while capping auto-detected workers at 4 in containerized environments.
2. **Mutual Exclusion Lock for Timed Drill ([backup_and_recovery_test.rb](file:///Users/abdul/Desktop/JS/ecommerce/e-commerce/backend-api/test/unit/backup_and_recovery_test.rb)):**
   - Added cross-process advisory locking (`flock`) on `/tmp/carty_dr_test_isolation.lock`.
   - Regular backup tests acquire a shared lock (`File::LOCK_SH`), running concurrently in parallel without blocking each other.
   - `test_Phase_B` requests an exclusive lock (`File::LOCK_EX`), pausing competing backup tests during the 17-second drill window while non-backup tests (models, controllers, AI services) continue in parallel.
   - Preserves all OPS-05 guarantees: `< 30.0s` RTO assertion was **not** relaxed; all integrity checks remain untouched.

---

## 6. Final Test Suite Results

### Test Execution Summary

| Test Suite | Command | Total Runs | Assertions | Failures | Errors | Duration | Exit Code |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **AI Regression & Evaluator** | `bin/rails test test/services/ai/retrieval_evaluator_test.rb test/services/ai/cross_catalog_generalization_test.rb` | 37 | 167 | 0 | 0 | 6.82s | **0** |
| **Full AI Service Suite** | `bin/rails test test/services/ai` | 151 | 738 | 0 | 0 | 9.48s | **0** |
| **Chat Controller Suite** | `bin/rails test test/controllers/api/v1/chat_controller_test.rb` | 9 | 69 | 0 | 0 | 2.25s | **0** |
| **Disaster Recovery Suite** | `bin/rails test test/unit/backup_and_recovery_test.rb` | 102 | 643 | 0 | 0 | 274.30s | **0** |
| **Full Backend Suite** | `bin/rails test` | **858** | **4262** | **0** | **0** | 311.79s | **0** |
| **Frontend Test Suite** | `npm test --prefix web-app -- --watchAll=false` | **73** | 23 suites | **0** | **0** | 2.56s | **0** |
| **Cross-Catalog Benchmark** | `bin/rails ai:retrieval:cross_catalog` | **105 queries** | 105 evaluations | **0** | **0** | 6.00s | **0** |

*All suites passed with zero failures and zero errors.*

---

## 7. Remaining Limitations

1. **Staging Environment Unverified:**  
   Verification was executed within the local Docker Compose multi-container architecture. Multi-tenant load testing and live cloud S3 offsite transport remain unverified against a dedicated staging deployment.
2. **Provider Contract Scope:**  
   Local tests utilize `DevEmbeddingProvider` and local pgvector HNSW indexing. Real OpenAI (`text-embedding-3-small`) / Groq API endpoints are guarded behind adapter interfaces but require live API keys for staging verification.
3. **Hardware Storage Contention:**  
   Although process synchronization prevents test-induced disk contention, production cold-start disaster recovery restoration speed will inherently depend on underlying AWS EBS / NVMe disk IOPS.

---

## 8. Release Classification

**Release Classification: Locally validated; staging unverified**

**Justification:**  
All code modifications have been verified through empirical evidence. The three out-of-catalog false positives were eliminated, reaching 100% rejection specificity while preserving 100% in-catalog recall. The full backend test suite passes with 0 failures across 858 tests. However, formal promotion to production candidate requires validation against the authorized staging cluster with live cloud S3 replication and real external LLM/embedding providers.
