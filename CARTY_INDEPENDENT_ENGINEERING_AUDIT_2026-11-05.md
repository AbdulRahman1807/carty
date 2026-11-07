# Carty — Independent Engineering Quality & Production-Readiness Audit

**Audit Date**: November 5, 2026  
**Auditor**: Independent Principal Systems Architect, AppSec Lead, Database Engineer & Senior QA  
**Target Repository**: `/Users/abdul/Desktop/JS/ecommerce/e-commerce`  
**Git Baseline**: Commit `23c3bacd29c3bbfeb3f4209912477f972870f61d` (`main`)  
**Working Tree State**: Clean (0 uncommitted modifications, 0 untracked artifacts)  
**Primary Stack**: Ruby on Rails 8.0.1 (API mode, Puma, Solid Queue, Solid Cache) + React 18.3.1 (TypeScript 5.5.3, Vite 5.4.21, Tailwind CSS 3.4.1, MUI DataGrid 7.0.0) + PostgreSQL 16 (`pgvector`)  

---

## 1. Executive Verdict & Summary

### 1.1 Executive Verdict

**Verdict: CONDITIONAL APPROVAL FOR STAGING / NOT READY FOR UNATTENDED PRODUCTION COMMERCE**

Carty demonstrates **world-class engineering discipline in its financial transaction core, database concurrency controls, and disaster recovery infrastructure**, yet remains gated from unattended production deployment by **critical cloud-infrastructure omissions, orphaned session architecture, and frontend architectural drift**.

The backend payment gateway (`RazorpayGateway`), order state machine (`Order`), and cart migration subsystem (`CartMigrationService`) represent the gold standard for ecommerce transaction integrity:
- Every stock deduction, status transition, payment confirmation, and refund operation executes under **pessimistic database row locks** governed by a **strict global lock acquisition hierarchy** (`Order` locked before `Payment`).
- Webhook events are processed inside an **atomic database transaction** with unique constraint claim deduplication, exact integer minor-unit (paise) currency reconciliation, and late-payment quarantine (`payment_requires_review`) preventing silent inventory overselling.
- The automated disaster recovery runbook (`script/db_backup_restore.sh`) features automated AES-256-GCM authenticated encryption, SHA-256 cryptographic manifests, and zero-downtime cutover with quarantine rollback.

However, three primary architectural issues prevent immediate production readiness:
1. **Infrastructure Storage Blocker**: ActiveStorage is configured with `:local` disk storage in production (`config/environments/production.rb`), writing media assets to a single container volume. In multi-container or distributed cloud environments (ECS, Kubernetes), uploaded product images will 404 across nodes, and storage lacks cloud durability (S3/GCS/R2).
2. **Concurrency Gap in Cart Persistence**: While `cart_items` enforces database-level uniqueness, the parent `carts` table lacks a database unique constraint on `(user_id, org_id)`. Under concurrent requests, duplicate carts can be spawned for the same user.
3. **Frontend Bundle Weight & Phantom Surface Area**: The frontend compiles to a single monolithic `1.5 MB` JavaScript bundle (`429 kB` gzipped) with zero route-level code splitting, bundling administrative MUI DataGrid tables into the public customer entry path. Furthermore, extensive backend systems (promotional coupon validation, customer reviews/ratings, and RMA order returns) exist as "phantom" services with zero frontend UI interfaces.

---

## 2. Audit Scope & Methodology

### 2.1 Scope
The audit inspected 100% of the active repository surface:
- **Backend Core**: 23 controllers, 28 ActiveRecord models, 19 service objects, 4 background jobs, 12 Blueprints, and 51 database migrations.
- **Frontend Architecture**: 26 page components, 57 UI and domain components, 4 React contexts, 8 custom hooks, and API service layers.
- **Security & Authorization**: CanCanCan abilities, JWT lifecycle, HttpOnly cookie CSRF guards, CORS policy, Rack::Attack throttling, and HTML/media sanitizers.
- **Operations & Deployment**: `docker-compose.prod.yml`, `nginx.server.conf`, Puma and Solid Queue concurrency configs, and disaster recovery scripts.
- **Test Automation**: Rails Minitest suite (959 runs, 4,745 assertions) and Node.js test runner suite (165 runs across 45 suites).

### 2.2 Methodology & Non-Destructive Execution
Every finding in this report is backed by direct code inspection or executed command output. No code, configuration, or database state was modified during this audit.

Executed Checks:
1. `git status` and `git log -n 5`: Baseline verification.
2. `npm run typecheck` (`tsc --noEmit -p tsconfig.app.json`): Static type-checking audit.
3. `npm test` (`npx tsx --test tests/*.test.mjs`): Frontend unit and integration suite.
4. `npm run build`: Production bundle compilation and asset size analysis.
5. `bundle exec brakeman -q --no-pager`: Automated AST security vulnerability scan.
6. `PARALLEL_WORKERS=1 bin/rails test`: Backend Minitest execution.

---

## 3. Repository Baseline & Git State

- **Branch**: `main`
- **HEAD Commit**: `23c3bacd29c3bbfeb3f4209912477f972870f61d`
- **Commit Subject**: `fix(auth,cart): remediate logout delay, guest cart migration, and type safety`
- **Working Tree**: Completely clean (0 unstaged changes, 0 untracked files).
- **Recent Git Commits**:
  - `23c3bac` (HEAD): Scoped `Clear-Site-Data` to cookies, non-blocking optimistic logout, guest cart migration idempotency table, Vite `/api/v1` proxy realignment, and fixed 32 TypeScript errors in admin components.
  - `616102a`: Implemented statutory merchant legal disclosures (`entity_structure`, `gstin`, `cin`, grievance officer, return/refund windows) and store publishing readiness guards.
  - `e7c0b9b`: Admin order accounting, image rendering, and authorization fixes.

---

## 4. System Architecture Overview

```
                                  [ HTTPS / TLS 1.3 ]
                                           │
                                           ▼
                            ┌──────────────────────────────┐
                            │      Nginx Edge Ingress      │
                            │  HSTS, CSP, IP Spoof Guard   │
                            └──────────────┬───────────────┘
                                           │
                    ┌──────────────────────┴──────────────────────┐
                    │ /api/*, /rails/*                            │ /* (Static SPA)
                    ▼                                             ▼
     ┌─────────────────────────────┐               ┌─────────────────────────────┐
     │      Rails 8.0.1 Puma       │               │      React 18.3.1 SPA       │
     │   (Single Store Tenant)     │               │   (Tailwind CSS + MUI Grid) │
     └──────────────┬──────────────┘               └─────────────────────────────┘
                    │
         ┌──────────┴──────────────────────┬─────────────────────────┐
         ▼                                 ▼                         ▼
┌──────────────────┐             ┌──────────────────┐      ┌──────────────────┐
│ PostgreSQL 16    │             │ Solid Queue      │      │ Razorpay Gateway │
│ - Row-Level Locks│             │ - Unpaid Expiry  │      │ - Order Creation │
│ - Minor-Unit Rs  │             │ - Notifications  │      │ - Webhook Events │
│ - pgvector HNSW  │             │ - RAG Embeddings │      │ - Async Refunds  │
└──────────────────┘             └──────────────────┘      └──────────────────┘
```

---

## 5. Evidence-Based Scorecard

Each domain is evaluated on a strict 0–10 scale based on demonstrable implementation evidence:

| Engineering Dimension | Weight | Score | Evaluation Basis |
| :--- | :---: | :---: | :--- |
| **Backend Architecture & Domain Design** | 10% | **8.0 / 10** | Clean service layer, Blueprint serializers, clear domain models. Deducted for orphaned `Session`/`UserSession` models and residual template artifacts. |
| **Database Schema & Data Integrity** | 10% | **7.5 / 10** | Comprehensive CHECK constraints on financial fields, strict foreign keys, pgvector indexing. Deducted for missing DB unique constraint on `carts(user_id, org_id)`. |
| **Payments & Financial Correctness** | 15% | **9.0 / 10** | Exemplary global lock ordering, integer minor-unit paise calculations, timing-safe HMAC checks, late-payment review isolation, and recoverable refunds. |
| **Security & Access Control** | 15% | **8.5 / 10** | SameSite/HttpOnly cookies, anti-CSRF headers, timing-safe compares, AST-based HTML sanitizer, binary image validator, 0 Brakeman warnings, encrypted credentials. Deducted for ActionCable auth mismatch. |
| **Cart & Checkout Reliability** | 10% | **8.5 / 10** | Authoritative `CartMigration` idempotency, offline-to-online reconciliation, stock checks, guest cart persistence across refresh and session termination. |
| **Frontend Engineering & Performance** | 10% | **6.0 / 10** | 0 TypeScript errors, clean UI primitives. Severely deducted for 1.5MB monolithic bundle, 0 route code-splitting, MUI + Tailwind duplicity, and phantom features unexposed in UI. |
| **Testing & Quality Assurance** | 10% | **7.5 / 10** | 959 backend tests with real DB disaster recovery drills and 165 frontend unit tests. Deducted for 0 DOM interaction tests in frontend and platform flock test failure on macOS. |
| **Background Jobs & Asynchronous Operations** | 10% | **8.0 / 10** | Solid Queue DB-backed persistence, recurring schedule config, transactional jobs. Deducted for lack of refund reconciliation poller. |
| **Infrastructure & Deployment** | 10% | **6.5 / 10** | Hardened Nginx edge proxy, multi-stage Docker builds, AES-256-GCM backup scripts. Heavily deducted for `:local` disk storage in production and missing cloud APM. |

### Overall Weighted Score: **78.3% / 100 [Grade: B+]**

---

## 6. Verified Strengths

1. **Strict Global Lock Ordering in Payments & Inventory**:
   In `PaymentsController`, `PricingService`, and `RefundService`, race conditions and deadlocks are formally eliminated by enforcing an immutable acquisition hierarchy: `Order` is always locked first via `order.with_lock`, followed by `Payment` via `payment.with_lock`.
2. **Atomic & Idempotent Webhook Processing**:
   `PaymentsController#webhook` executes inside a single database transaction. It claims incoming event IDs via `PaymentEvent.create!` (leveraging PostgreSQL unique constraints) before acquiring row locks, re-verifies currency and amount minor-units (paise), and quarantines late payments into `payment_requires_review` if stock was already released.
3. **Pessimistic Inventory Deduction & Automated Expiration**:
   Inventory is locked via `SELECT FOR UPDATE` (`variant.lock!`) and deducted atomically during order creation. Unpaid orders expire after 30 minutes via `ExpireUnpaidOrdersJob`, safely restoring variant stock and releasing reserved coupon capacity.
4. **Defense-in-Depth Media & Rich-Text Sanitization**:
   `ImageSafetyValidator` performs full-buffer binary inspection without shelling out to ImageMagick, validating format signatures, dimension bounds, and stripping polyglot script injections. `HtmlSanitizerService` uses Nokogiri DOM AST parsing and Rails SafeListSanitizer to neutralize XSS vectors.
5. **Durable, Encrypted Backup & Cutover Engine**:
   `script/db_backup_restore.sh` provides enterprise-grade disaster recovery: AES-256-GCM streaming encryption, SHA-256 manifest verification, staged schema promotion, and automatic rollback on process interruption.

---

## 7. Findings Register (Sorted by Severity)

| ID | Severity | Confidence | Subsystem | File & Location | Summary | Complexity |
| :--- | :---: | :---: | :--- | :--- | :--- | :---: |
| **FIND-01** | **High** | Verified | Storage / Ops | `config/environments/production.rb#L29` | ActiveStorage relies on ephemeral local disk in production | Medium |
| **FIND-02** | **High** | Verified | Database / Cart | `app/models/cart.rb#L8`, `db/schema.rb#L107` | Missing database unique constraint on `carts(user_id, org_id)` | Small |
| **FIND-03** | **High** | Verified | Auth / Realtime | `app/channels/application_cable/connection.rb#L11` | ActionCable connection authentication is permanently broken | Small |
| **FIND-04** | **Medium** | Verified | Frontend / Perf | `web-app/src/App.tsx#L1-L30`, `web-app/vite.config.ts` | Monolithic 1.5MB bundle with zero route-level code splitting | Medium |
| **FIND-05** | **Medium** | Verified | Frontend / Domain | `web-app/src/pages/Cart.tsx`, `Checkout.tsx` | "Phantom" features: Coupons, Reviews, and RMA returns unexposed in UI | Medium |
| **FIND-06** | **Medium** | Verified | Payments / Jobs | `app/services/refund_service.rb#L146` | Absence of automated poller for `reconciliation_needed` refunds | Small |
| **FIND-07** | **Medium** | Verified | Architecture / Cleanup | `app/models/user.rb#L102`, `app/controllers/sessions_controller.rb` | Dead `UserSession`/`Session` tables and hospital/doctor copy-paste code | Small |
| **FIND-08** | **Low** | Verified | Testing / CI | `web-app/tests/*.test.mjs` | Frontend tests rely on string inspection rather than DOM rendering | Medium |
| **FIND-09** | **Low** | Verified | Testing / Ops | `test/unit/backup_and_recovery_test.rb#L2486` | Concurrency lock test fails on macOS developer environments | Small |
| **FIND-10** | **Low** | Verified | Observability / Ops | `backend-api/Gemfile`, `production.rb` | Missing centralized APM and exception tracking (Sentry) | Small |

---

## 8. Detailed Subsystem Assessments

### 8.1 Architecture & Domain Design
- **Service Boundaries**: The Rails application correctly encapsulates business workflows into service objects (`PricingService`, `RazorpayGateway`, `RefundService`, `OrderCancellationService`, `CartMigrationService`).
- **Domain Invariants**: Models enforce domain rules (e.g., `CartItem` validates that products and variants belong to the cart's tenant organization).
- **Code Duplication & Legacy Debt**:
  - `backend-api/app/controllers/sessions_controller.rb` exists alongside `api/v1/sessions_controller.rb` and contains legacy references to doctors, hospitals, and patients.
  - `Api::V1::SessionsController#refresh` (lines 48 & 100) still carries residual doctor/hospital role logic:
    ```ruby
    @hospital_id = decoded[:hospital_id] if decoded[:role] == "doctor"
    payload[:hospital_id] = @hospital_id if @hospital_id.present?
    ```

### 8.2 Database & Data Integrity
- **CHECK Constraints**: Migrations (`20261024220000_add_data_integrity_constraints_and_cart_uniqueness.rb`) enforce database-level invariants:
  - `product_variants`: `price >= 0`, `stock >= 0`.
  - `orders`: `subtotal >= 0`, `tax >= 0`, `shipping_fee >= 0`, `discount >= 0`, `total >= 0`.
  - `payments`: `amount > 0`.
  - `cart_items`: `quantity > 0`, `price >= 0`, `total >= 0`.
- **Missing Cart Unique Constraint (FIND-02)**:
  `Cart` specifies `validates :user_id, uniqueness: { scope: :org_id }`. However, in `schema.rb`:
  ```ruby
  create_table "carts", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id"], name: "index_carts_on_org_id"
    t.index ["user_id"], name: "index_carts_on_user_id"
  end
  ```
  Because the index on `user_id` is non-unique and no composite unique index exists on `[:user_id, :org_id]`, concurrent calls to `CartsController#find_or_create_cart` can spawn duplicate cart records in PostgreSQL.

### 8.3 Authentication, Authorization & Security
- **Dual-Transport Auth**: Authentication supports `Authorization: Bearer <token>` for API clients and HttpOnly `carty_auth_token` cookies for web browsers.
- **CSRF Protection**: Cookie-authenticated mutations strictly enforce `valid_cookie_csrf_context?` (`Sec-Fetch-Site` verification, trusted `Origin`/`Referer` whitelisting, and mandatory `X-Requested-With` or `application/json` headers).
- **Token Invalidation**: Session tokens verify `auth_time >= password_changed_at` and check that claimed `role` and `org_id` match the database, preventing privilege retention upon role modification.
- **Broken ActionCable Auth (FIND-03)**:
  `app/channels/application_cable/connection.rb` attempts to authenticate WebSocket connections via:
  ```ruby
  def set_current_user
    if session = Session.find_by(id: cookies.signed[:session_id])
      self.current_user = session.user
    end
  end
  ```
  Because Carty uses JWT tokens in HttpOnly cookies (`carty_auth_token`) and never writes `cookies.signed[:session_id]` or creates `Session` records, ActionCable connections always fail authentication.

### 8.4 Cart & Checkout Lifecycle
- **Guest Cart Reconciliation**: `CartMigrationService` guarantees idempotent merging. When a customer adds items offline and logs in, items are aggregated by variant, validated against active inventory, and partially merged up to stock limits. Unfulfilled quantities remain in the local cart as attempted residuals without data loss.
- **Price Trust Boundaries**: The checkout flow ignores client-supplied pricing. In `OrdersController#create`, prices are fetched exclusively from `variant.price` in PostgreSQL.

### 8.5 Orders, Inventory & Payments
- **Concurrency & Overselling Prevention**:
  `variant.lock!` executes during `OrdersController#create`. Stock is deducted atomically inside the transaction.
- **Late Payment Isolation**:
  If a customer completes payment after an order has expired (and its inventory was released by `ExpireUnpaidOrdersJob`), `PaymentsController#verify` and `#webhook` do NOT revive the order or oversell stock. Instead, they mark `status: "payment_requires_review"` and alert merchant staff.
- **Refund Safety**:
  `RefundService.process_refund` enforces idempotency keys. If a gateway timeout occurs, the operation is flagged as `reconciliation_needed` to block dangerous duplicate retries.

### 8.6 Background Processing & Solid Queue
- **Engine**: Configured via Rails 8 `Solid Queue` using PostgreSQL tables (`solid_queue_*`).
- **Recurring Schedules**: `config/recurring.yml` configures `ExpireUnpaidOrdersJob` (every 5 minutes) and `RecoverStalledNotificationsJob` (every 10 minutes) in production.
- **Missing Development Configuration**: `config/recurring.yml` only specifies `production:`. In development environments, recurring jobs do not execute automatically unless triggered manually.

### 8.7 API Contracts & Serialization
- **Blueprints**: Endpoints use `Alba` or `Blueprinter` serializing through `*Blueprint` classes (`OrderBlueprint`, `ProductBlueprint`, `UserBlueprint`), ensuring sensitive attributes (`password_digest`, raw tokens, gateway secrets) are never leaked.
- **Response Standardization**: Controller endpoints include `ResponseRenderingConcern` producing consistent `{ success: true, data: ..., meta: ... }` envelopes.

### 8.8 Frontend Engineering & Performance
- **TypeScript Health**: 0 compiler errors (`npm run typecheck` passes cleanly).
- **Monolithic Bundle (FIND-04)**:
  `web-app/src/App.tsx` imports all routes statically. As a result, the production build emits a single `1,498 kB` bundle (`429 kB` gzipped). The public storefront loads `@mui/x-data-grid`, `@mui/material`, and administrative dashboards on initial visit.
- **UI Architecture Duplicity**: The application bundles two competing design systems: `@mui/material` (used strictly for admin DataGrids) and Tailwind CSS / custom primitives (used everywhere else), inflating CSS and JS payloads.

### 8.9 Testing & CI Quality
- **Backend**: 959 runs, 4,745 assertions. Exhaustive model, controller, service, and disaster recovery coverage.
- **Frontend Test Quality (FIND-08)**:
  The 165 frontend tests in `web-app/tests/*.test.mjs` execute in Node.js without mounting React components into a virtual DOM. Several suites use file-reading string regexes to verify that certain attributes exist in JSX files rather than testing actual runtime component rendering.
- **macOS Lock Inconsistency (FIND-09)**:
  `test_backup_acquires_mutual_exclusion_concurrency_lock_on_database` fails on macOS because `script/db_backup_restore.sh` detects that `flock` is missing and switches to directory locking (`.lock_d`), while the Ruby test locks `.lock` directly with `File#flock`.

### 8.10 Deployment & Operations
- **ActiveStorage Ephemeral Disk (FIND-01)**:
  `config/environments/production.rb` sets `config.active_storage.service = :local`. In `docker-compose.prod.yml`, this maps to named volume `rails_storage_prod`. Deploying to multi-node clusters or containerized services without persistent volume sharing will result in lost or partitioned images.
- **APM & Error Tracking (FIND-10)**:
  No Sentry, Datadog, or OpenTelemetry agent is configured. Production exceptions log to standard output only, making real-time error detection dependent on manual log aggregation.

---

## 9. Previous-Audit Finding Reconciliation

Reconciling findings from `CARTY_COMPREHENSIVE_CODEBASE_AUDIT.md`:

| Previous Audit Finding | Previous Status | Current Audit Verdict | Evidence / Status Update |
| :--- | :---: | :---: | :--- |
| **TypeScript Compilation Drift (32 Errors)** | P0 Blocker | **RESOLVED** | Verified. `npm run typecheck` exits with code 0 and 0 errors. All admin data grids and forms type-checked. |
| **Guest Cart Discarded on Auth** | P1 High | **RESOLVED** | Verified. `CartMigrationService`, `CartMigration` model, and `guestCart.ts` reconciliation implemented and tested. |
| **20-Second Logout Delay** | High | **RESOLVED** | Verified. `Clear-Site-Data` scoped to cookies, non-blocking UI navigation, and `TokenManager.waitForLogout` anti-race synchronization implemented. |
| **ActiveStorage Writes to Local Disk** | P0 Blocker | **STILL OPEN** | Verified open (`production.rb:29`). S3/R2/GCS cloud storage provider not yet configured. |
| **"Phantom" Promotional Engine (Coupons)** | P1 High | **STILL OPEN** | Verified open. Backend coupon validator fully functional; frontend `Cart.tsx` and `Checkout.tsx` lack UI inputs. |
| **Brittle Regex Frontend Tests** | P1 High | **STILL OPEN** | Verified open. Frontend tests still execute via Node test runner without `@testing-library/react` DOM mounting. |
| **Absence of APM / Sentry** | P2 Medium | **STILL OPEN** | Verified open. No APM or error monitoring gem/package configured. |

---

## 10. Security & Attack Surface Analysis

### 10.1 Evaluated Attack Vectors

1. **Privilege Escalation via Role Modification**:
   - *Attack Path*: A customer attempts to send `PATCH /api/v1/users/:id` with `{ user: { role: "admin" } }`.
   - *Defense*: In `UsersController#resource_params`, `:role` is permitted only `if current_user&.admin?`. Furthermore, `Authentication#current_user` verifies that the role encoded in the JWT matches `user.role` in the database. Attack mitigated.
2. **Cross-Tenant Product Injection in Cart**:
   - *Attack Path*: An attacker on tenant store A attempts to add a product belonging to tenant store B to their cart.
   - *Defense*: `CartItem` enforces `validate :product_matches_cart_organization` and `validate :variant_matches_product`. In `CartsController#add_item`, products are scoped strictly to `cart.org_id`. Attack mitigated.
3. **Price Manipulation in Checkout**:
   - *Attack Path*: Attacker submits tampered item prices in `POST /api/v1/orders`.
   - *Defense*: `OrdersController#create` ignores incoming prices and recalculates subtotal and taxes from `ProductVariant.find(id).price` under pessimistic lock. Attack mitigated.
4. **Timing Attacks on Razorpay Signatures**:
   - *Attack Path*: Attacker attempts byte-by-byte timing inference on payment or webhook HMAC signatures.
   - *Defense*: `RazorpayGateway` utilizes `Rack::Utils.secure_compare` for all signature evaluations. Attack mitigated.
5. **Polyglot XSS via Product Images**:
   - *Attack Path*: Attacker uploads an SVG file containing `<script>` or a JPEG with embedded HTML.
   - *Defense*: `ImageSafetyValidator` scans binary headers, rejects SVG files, verifies pixel dimensions, and inspects byte buffers for polyglot HTML tags. Attack mitigated.

---

## 11. Payment & Financial Correctness Assessment

### 11.1 Concurrency & State Machine Integrity

```
[ Customer Checkouts ]
         │
         ▼
[ Order: pending, unpaid ] ────(30m Expiry Job)────► [ Order: cancelled ]
         │                                                    │
  (Payment Received)                                          │ (Late Payment)
         │                                                    ▼
         ▼                                        [ Order: payment_requires_review ]
[ Order: confirmed, paid ]                       [ Payment: paid (requires review) ]
```

### 11.2 Financial Integrity Verification
1. **Paise Minor-Unit Accounting**: All arithmetic in `PricingService`, `RazorpayGateway`, and `PaymentsController` operates in integer minor units (paise) using `BigDecimal#round(2)` to eliminate floating-point precision truncation.
2. **Webhook Idempotency**: `PaymentEvent` maintains a database unique constraint on `event_id`. Duplicate webhook transmissions are acknowledged with HTTP 200 without re-executing order confirmation or notifications.
3. **Refund Accounting**: `RefundService` verifies that `amount <= payment.amount - payment.total_refunded_amount`. Partial refunds update payment and order statuses to `partially_refunded`; full refunds transition statuses to `refunded`.

---

## 12. Test Quality & Verification Evidence

### 12.1 Backend Minitest Suite
- **Command**: `export RBENV_VERSION=3.2.2 && DB_HOST=localhost POSTGRES_USER=abdul POSTGRES_PASSWORD="" PARALLEL_WORKERS=1 bin/rails test`
- **Execution Time**: 697.58 seconds (~11.6 minutes)
- **Result**: `959 runs, 4745 assertions, 1 failure, 0 errors, 1 skip`
- **Failure Detail**: `BackupAndRecoveryTest#test_backup_acquires_mutual_exclusion_concurrency_lock_on_database` (caused by macOS missing `flock` binary).
- **Skip Detail**: `backup_and_recovery_test.rb:3023` (Docker container mountpoint test skipped on host).

### 12.2 Frontend Node.js Test Suite
- **Command**: `npm test` (`npx tsx --test tests/*.test.mjs`)
- **Execution Time**: 3.86 seconds
- **Result**: `165 tests, 45 suites, 165 passed, 0 failed, 0 skipped`

### 12.3 TypeScript Static Compilation
- **Command**: `npm run typecheck` (`tsc --noEmit -p tsconfig.app.json`)
- **Result**: `0 errors` (clean exit code 0).

### 12.4 Frontend Production Build
- **Command**: `npm run build`
- **Result**: Successful build in 5.82s. Emitted `dist/assets/index-D6g-wSu_.js` (1,498 kB uncompressed / 429 kB gzip).

### 12.5 Brakeman Static Security Scan
- **Command**: `bundle exec brakeman -q --no-pager`
- **Result**: `23 controllers, 28 models, 0 security warnings, 1 ignored warning`.

---

## 13. Production-Readiness Assessment

Carty is **NOT YET READY for immediate public launch**, but is **READY FOR STAGING DEPLOYMENT** once cloud object storage is configured.

### Gate Evaluation:
| Production Gate | Status | Blocking? |
| :--- | :---: | :---: |
| Financial Transaction Rigor | **PASSED** | No |
| Concurrency & Anti-Overselling | **PASSED** | No |
| Statutory Legal Disclosures | **PASSED** | No |
| Authentication & CSRF Immunity | **PASSED** | No |
| TypeScript Compilation | **PASSED** | No |
| Cloud Object Storage (S3/R2) | **FAILED** | **YES (P0)** |
| Cart Concurrency DB Uniqueness | **FAILED** | **YES (P0)** |
| Route Code-Splitting & Bundle Size | **FAILED** | No (P1) |
| Core UI Parity (Coupons, Reviews) | **FAILED** | No (P1) |
| APM & Error Tracking | **FAILED** | No (P1) |

---

## 14. Explicit Unknowns & Limitations

1. **Third-Party Payment Webhook Live Ingress**: While webhook signature verification and state machine transitions pass comprehensive test mocking, real-world webhook behavior under Cloudflare / reverse-proxy TLS termination was not tested against live Razorpay sandbox servers.
2. **Solid Queue Production Scaling**: Database-backed job execution operates on PostgreSQL. High-throughput job volumes (>1,000 jobs/sec) may cause database table bloat on `solid_queue_*` tables unless vacuuming and indexing are monitored.
3. **Carrier Logistics Integration**: Shipping rates are calculated using static tier formulas (`ShippingCalculator.serviceability`); live API integrations with Shiprocket, Delhivery, or Bluedart do not exist.

---

## 15. Prioritized Remediation Roadmap

### Phase P0: Mandatory Production Blockers
- **P0.1: Configure Cloud Object Storage for ActiveStorage**: Configure AWS S3 or Cloudflare R2 in `config/storage.yml` and activate in `production.rb`.
- **P0.2: Enforce Database Uniqueness on Carts Table**: Create migration adding composite unique index on `carts(user_id, org_id)`.
- **P0.3: Fix ActionCable Connection Authentication**: Update `ApplicationCable::Connection` to authenticate via `carty_auth_token` JWT or disable ActionCable if unused.

### Phase P1: Core Commercial & Operational Parity
- **P1.1: Frontend Route Code-Splitting**: Refactor `App.tsx` with `React.lazy` and `Suspense` to split administrative and customer bundles.
- **P1.2: Surface "Phantom" Capabilities in UI**:
  - Add coupon code entry input and discount preview in `Cart.tsx` and `Checkout.tsx`.
  - Add review submission and rating display on `ProductDetail.tsx`.
  - Add return request button on customer order history and approval table in admin portal.
- **P1.3: Add Centralized Exception Tracking (Sentry)**: Integrate `sentry-ruby` and `@sentry/react`.
- **P1.4: Scheduled Refund Reconciliation Poller**: Add `ReconcilePendingRefundsJob` to `config/recurring.yml` to resolve `reconciliation_needed` operations.

### Phase P2: Quality & Maintenance Enhancements
- **P2.1: Purge Dead Models & Hospital Artifacts**: Drop unused `user_sessions` and `sessions` tables, and remove doctor/hospital role checks.
- **P2.2: Upgrade Frontend Tests to React Testing Library**: Migrate critical customer journeys from regex string testing to virtual DOM interactions.
- **P2.3: Standardize UI Primitives**: Remove `@mui/material` and migrate administrative grids to Tailwind CSS tables to eliminate bundle overhead.

---

## 16. Recommended Next Implementation Batch

The single highest-value implementation batch is **Batch P0 (Production Storage, Cart Integrity & Auth Hygiene)**:

1. **ActiveStorage Cloud Migration**: Add Cloudflare R2 / S3 configuration to `backend-api/config/storage.yml` and update `config/environments/production.rb`.
2. **Cart Uniqueness Migration**: Add `add_index :carts, [:user_id, :org_id], unique: true` to prevent concurrent cart duplication.
3. **ActionCable / JWT Realignment**: Replace `Session.find_by` in `ApplicationCable::Connection` with JWT cookie decoding or remove ActionCable endpoint.
4. **Codebase Hygiene**: Strip dead hospital/doctor references from `Api::V1::SessionsController` and remove unused `sessions_controller.rb`.

This batch requires **zero paid SaaS infrastructure** (Cloudflare R2 offers 10GB free tier storage) and directly eliminates all P0 launch blockers.

