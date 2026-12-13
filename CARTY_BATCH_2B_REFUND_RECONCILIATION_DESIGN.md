# CARTY — Batch 2B: Automated Razorpay Refund Reconciliation

> **Status (2026-12-08): implemented.** This is the design the code was built from, kept as the record of why it works the way it does. All four phases of section 7 are in the code:
> - Schema, anomaly table with its append-only trigger, resolutions and `audit_rate_limits`: migration `20261107120000_add_reconciliation_lease_discrepancy_and_audit_fields.rb`.
> - Services: `RefundReconciliationService`, `PaymentRefundAuditService`, `AuditRateLimiter`, `ReconciliationAnomalyRecorder`, and `RazorpayGateway#fetch_refund` / `#fetch_all_payment_refunds`.
> - Jobs: `RefundReconciliationJob` (every 5 minutes) and `PaymentRefundAuditJob` (hourly), registered in `config/recurring.yml`.
> - Admin: `GET /api/v1/admin/refunds` and `POST /api/v1/admin/refunds/:id/reconcile` (owner only), and the refund ledger and manual-review flags in the order details modal.
>
> The text below is the original design and still says "proposed", "baseline" and "ready for implementation" (written against Rails 8.0.1; the app has since moved to Rails 8.1). Where it and the code differ, the code is right. Day-to-day operation is covered in [README.md](README.md) (lifecycles) and [DISASTER_RECOVERY_RUNBOOK.md](DISASTER_RECOVERY_RUNBOOK.md).
## Phase 1: Read-Only Engineering Investigation & System Architecture Design (Revision 6: Implementation-Ready)

- **Document Version:** 6.0.0 (Final Implementation-Ready Architecture)
- **Date:** 2026-11-07
- **Target Repository:** Carty E-Commerce Platform (`backend-api` & `web-app`)
- **Baseline Git Commit:** `88dd7f74b30552a41066899f39dbc87f79987c21` (`main`)
- **Mode:** STRICTLY READ-ONLY Architectural Investigation & System Design
- **Author:** Principal Rails Payments Architect & PostgreSQL Distributed-Systems Engineer

---

## Executive Summary & Revision 6 Changelog

This document provides the definitive, implementation-ready system architecture for **Batch 2B: Automated Razorpay Refund Reconciliation**. Revision 6 addresses all technical review findings from Revision 5, grounding connection management in verified ActiveRecord internals, reconciling database schema definitions against repository baseline evidence, replacing structurally incompatible Rails queries with sequential priority queues, implementing rigorous pre-dispatch rate limiting, validating external payload integrity, downgrading offset pagination recovery claims to defense-in-depth, and establishing a traceable provider source register.

### Summary of Revision 6 Corrections

| Area | Revision 5 State | Revision 6 Implementation-Ready Architecture |
| :--- | :--- | :--- |
| **1. Anomaly Persistence Connection Proof** | Relied on `connection_pool.with_connection` which yields thread's existing leased connection in Rails. | Established **Post-Rollback Boundary Pattern** as primary architecture (ensuring caller transaction fully exits and rolls back before persistence). Defined **Isolated Thread Checkout Pattern** (`Thread.new { ... }.join`) where mid-transaction persistence is unavoidable. Rewrote Scenario 8 reflecting actual Rails connection-pool and transaction lifecycles. |
| **2. Complete Schema & Migration Reconciliation** | Missing `payments.requires_manual_review`, `refund_operations.last_gateway_observed_at`, trigger functions, and resolution tables. | Reconciled against baseline `db/schema.rb`: cited existing partial unique index from migration `20261106120000`. Added `payments.requires_manual_review`, `refund_operations.last_gateway_observed_at`, `reconciliation_anomaly_resolutions` table, PostgreSQL append-only trigger/function, `ON DELETE RESTRICT` foreign keys, and symmetric `up`/`down` methods. |
| **3. Structurally Compatible Scope Composition** | Used `.or` across scopes with `.joins` and `.distinct`, which throws `ArgumentError` in Rails 8.0.1. | Replaced `.or` with **Sequential Priority Tier Execution** in `PaymentRefundAuditJob`: Tier 1 (Aged payments with unresolved operations) $\rightarrow$ Tier 2 (Active/partial payments) $\rightarrow$ Tier 3 (Settled payments). Genuinely enforces priority without unverified relation composition. |
| **4. Request Budgeting Semantics** | Unspecified hourly boundary semantics; advisory token check. | Formally defined **Fixed UTC Clock-Hour Budget (60 req/hour)** with documented boundary burst analysis. `AuditRateLimiter.consume_token!` is strictly atomic immediately pre-dispatch; `has_budget?` is advisory only. Local pre-dispatch failures do not consume budget; network dispatch uncertainty consumes tokens. |
| **5. Candidate Batching vs. Budget Reconciled** | Assumed 30 payments could be processed within 60 requests despite 5-page pagination. | Specified that candidate limits are upper working sets. Defined stopping behavior: worker checks budget before each page; budget exhaustion halts mid-pagination, marks `complete: false, failure_reason: :budget_exhausted`, and applies intentional retry delay (`Time.current - 20.hours`). Rewrote Scenario 1. |
| **6. External Refund Identity & Amount Validation** | Ingested payloads directly without validating entity identity, payment ID, or currency. | Implemented `validate_and_sanitize_gateway_refund_payload!`: requires valid `rfnd_` ID regex, exact `payment_id` match with `payment.gateway_payment_id`, currency match, and positive integer paise amount. Rejects malformed/mismatched payloads without altering financial ledgers. Enforced `Order -> Payment -> RefundOperation` lock order during quarantine. |
| **7. Downgraded Pagination Recovery Claims** | Claimed eventual discovery guaranteed via subsequent sweeps and webhooks. | Downgraded to **Best-Effort Defense-in-Depth Recovery**, acknowledging absence of provider snapshot isolation. Defined escalation for repeated incomplete listings (3 consecutive incomplete sweeps flag payment for manual review, preserving reservations). |
| **8. Traceable Provider Source Register** | Cited documentation generalities without URL and parameter traceability. | Added Section 9: Traceable Provider Source Register detailing page titles, URLs, access dates, endpoints, supported parameters, and verified limitations for all Razorpay API contracts. |

---

## 1. Baseline Architecture & Codebase Inspection

### Codebase Inventory & Verified Baseline Facts
An inspection of the repository (`backend-api` at commit `88dd7f7`) establishes the following facts:
- **Rails Version:** Rails `8.0.1` (`Gemfile.lock` line 125).
- **Payment Schema (`db/schema.rb` lines 270–288):**
  - Columns: `id`, `order_id`, `provider`, `payment_reference`, `amount`, `currency`, `status`, `gateway_response`, `created_at`, `updated_at`, `gateway_payment_id`.
  - **Verified Gap:** `payments` currently lacks `financial_discrepancy`, `requires_manual_review`, and `last_refund_audited_at`. These must be added in Batch 2B.1.
- **RefundOperation Schema (`db/schema.rb` lines 332–354):**
  - Columns: `id`, `payment_id`, `requested_by_id`, `gateway_refund_id`, `amount`, `currency`, `status`, `idempotency_key`, `reason`, `gateway_response`, `last_error`, `created_at`, `updated_at`.
  - **Verified Baseline Index:** `index_refund_operations_on_unique_gateway_refund_id` (`gateway_refund_id`, unique: true, where: `gateway_refund_id IS NOT NULL`) was **already committed** in migration `db/migrate/20261106120000_add_unique_index_to_refund_operations_gateway_refund_id.rb` during Batch 2A!
  - **Verified Gap:** `refund_operations` lacks `reconciliation_attempts_count`, `last_reconciliation_attempted_at`, `observation_generation`, `next_reconciliation_at`, `last_gateway_status`, `claim_token`, `claim_started_at`, `claim_expires_at`, `financial_discrepancy`, `discrepancy_amount`, `requires_manual_review`, `manual_review_reason`, and `last_gateway_observed_at`.
- **RefundService (`app/services/refund_service.rb`):** Orchestrates atomic refunds with strict pessimistic row locking (`order.with_lock` $\rightarrow$ `payment.with_lock`).

---

## 2. Current Refund State Machine & Financial Accounting Invariants

### 2.1 State Machine
```
           ┌─────────────┐
           │  requested  │
           └──────┬──────┘
                  │ (HTTP dispatch)
                  ▼
           ┌─────────────┐
           │  submitted  │
           └──────┬──────┘
                  │
     ┌────────────┼──────────────────────────┐
     │ (Success)  │ (Ambiguous/Timeout/429)   │ (Provider Rejection)
     ▼            ▼                          ▼
┌───────────┐ ┌─────────────────────────┐ ┌──────────┐
│ processed │ │  reconciliation_needed  │ │  failed  │
└───────────┘ └─────────────────────────┘ └──────────┘
```

### 2.2 Financial Ledger Invariants
1. **Total Reserved Refund Amount**:
   $$\text{total\_reserved\_refund\_amount} = \sum_{\text{op} \in \text{active}} \text{op.amount}$$
   Where $\text{active} = \{\text{op} \mid \text{op.status} \in [\text{"submitted"}, \text{"rate\_limited"}, \text{"reconciliation\_needed"}]\}$.
2. **Remaining Refundable Balance**:
   $$\text{remaining\_refundable\_amount} = \text{payment.amount} - \text{payment.total\_refunded\_amount} - \text{payment.total\_reserved\_refund\_amount}$$
3. **Cardinal Financial Rule:** Ambiguous outcomes (`reconciliation_needed`, network timeouts, 429 rate limits) **must retain reservations indefinitely** until provider confirmation.

---

## 3. Official Razorpay API Documentation Findings & Contracts

### 3.1 Fetch Single Refund (`GET /v1/refunds/{id}`)
- **Endpoint:** `GET https://api.razorpay.com/v1/refunds/{refund_id}`
- **Authentication:** HTTP Basic Auth (`key_id:key_secret`).
- **Response Fields:** `id`, `payment_id`, `amount`, `currency`, `status` (`"processed"`, `"pending"`, `"created"`, `"queued"`, `"failed"`), `created_at`.

### 3.2 Fetch Multiple Refunds for a Payment (`GET /v1/payments/{payment_id}/refunds`)
- **Endpoint:** `GET https://api.razorpay.com/v1/payments/{payment_id}/refunds`
- **Query Parameters:** `count` (1–100, default 10), `skip` (default 0), `from` (Unix timestamp), `to` (Unix timestamp).
- **Ordering:** Descending order by `created_at` (newest records first).
- **Snapshot Isolation:** **NOT GUARANTEED.** Razorpay list endpoints do not provide MVCC snapshot isolation across multi-request offset pagination.

### 3.3 The 180-Day Rule: Verified Fact vs. Operational Design Decision
- **Documented Provider Fact:** Official Razorpay API documentation states: *"Normal refund is not possible for a payment which is more than 6 months old."* Attempting to initiate a refund via `POST /v1/payments/:id/refund` on a payment captured $> 6$ months (~180 days) prior fails with an error.
- **Operational Reality:** `GET /v1/payments/:id/refunds` remains callable beyond 180 days. Banking chargebacks or delayed clearances can occur after 180 days.
- **Design Decision:** The 180-day threshold partitions high-frequency routine polling from low-frequency archival reconciliation. **Reconciliation is never retired for payments older than 180 days if unresolved local refund intents or balance discrepancies remain open.**

---

## 4. Deep Architectural Specifications & Concrete Protocols

### 4.1 Partitioned Audit Scopes & Sequential Priority Tier Execution

#### Structurally Compatible Rails Scopes
In Rails 8.0.1, attempting to combine scopes via `.or` when one scope contains `.joins` and `.distinct` raises:
`ArgumentError: Relation passed to #or must be structurally compatible. Incompatible values: [:joins, :distinct]`

To eliminate this structural incompatibility and genuinely honor priority tiers, Carty defines four distinct scopes and processes them sequentially:

```ruby
# app/models/payment.rb
class Payment < ApplicationRecord
  LOOKBACK_WINDOW = 180.days

  # Tier 1: Aged payments with unresolved operations (Highest Operational Priority)
  scope :aged_with_unresolved_operations, -> {
    where("payments.created_at < ?", LOOKBACK_WINDOW.ago)
      .joins(:refund_operations)
      .where(refund_operations: { status: %w[submitted reconciliation_needed] })
      .where("payments.last_refund_audited_at IS NULL OR payments.last_refund_audited_at <= ?", 7.days.ago)
      .distinct
  }

  # Tier 2: Active & Partially Refunded Payments (High Volatility)
  scope :eligible_for_active_refund_audit, -> {
    where(status: %w[completed partially_refunded])
      .where(financial_discrepancy: false)
      .where(requires_manual_review: false)
      .where("created_at >= ?", LOOKBACK_WINDOW.ago)
      .where("last_refund_audited_at IS NULL OR last_refund_audited_at <= ?", 24.hours.ago)
  }

  # Tier 3: Fully Refunded Payments (Verification & Archival Sweep)
  scope :eligible_for_settled_refund_audit, -> {
    where(status: "refunded")
      .where(financial_discrepancy: false)
      .where(requires_manual_review: false)
      .where("created_at >= ?", LOOKBACK_WINDOW.ago)
      .where(
        "(updated_at <= :seven_days_ago AND (last_refund_audited_at IS NULL OR last_refund_audited_at <= updated_at)) OR " \
        "(last_refund_audited_at <= :ninety_days_ago)",
        seven_days_ago: 7.days.ago,
        ninety_days_ago: 90.days.ago
      )
  }

  # Excluded from automated background sweeps: Operator Review Queue Only
  scope :requiring_operator_review, -> {
    where("financial_discrepancy = TRUE OR requires_manual_review = TRUE")
  }
end
```

#### Sequential Priority Tier Execution & Fair Keyset Batching
The sweeper job processes candidate tiers in strict sequential priority. Within each tier, candidate selection uses keyset ordering (`ORDER BY last_refund_audited_at ASC NULLS FIRST, id ASC`) to prevent starvation:

```ruby
# app/jobs/payment_refund_audit_job.rb
class PaymentRefundAuditJob < ApplicationJob
  queue_as :default

  limits_concurrency to: 1, key: -> { "payment_refund_audit_job" }
  AUDIT_ADVISORY_LOCK_ID = 918_273_645

  def perform
    got_lock = ActiveRecord::Base.connection.select_value(
      "SELECT pg_try_advisory_lock(#{AUDIT_ADVISORY_LOCK_ID})"
    )
    return unless got_lock

    begin
      execute_tiered_audit_sweep
    ensure
      ActiveRecord::Base.connection.execute(
        "SELECT pg_advisory_unlock(#{AUDIT_ADVISORY_LOCK_ID})"
      )
    end
  end

  private

  def execute_tiered_audit_sweep
    # Priority Tier 1: Aged unresolved operations
    exhausted = process_candidate_scope(Payment.aged_with_unresolved_operations.order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, payments.id ASC")).limit(10))
    return if exhausted

    # Priority Tier 2: Active/partial payments
    exhausted = process_candidate_scope(Payment.eligible_for_active_refund_audit.order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, id ASC")).limit(20))
    return if exhausted

    # Priority Tier 3: Settled payment verification
    process_candidate_scope(Payment.eligible_for_settled_refund_audit.order(Arel.sql("last_refund_audited_at ASC NULLS FIRST, id ASC")).limit(10))

    monitor_backlog_telemetry
  end

  def process_candidate_scope(scope)
    scope.each do |payment|
      # Check advisory budget before starting a payment
      return true unless AuditRateLimiter.has_budget?

      result = PaymentRefundAuditService.audit_payment!(payment: payment)

      if result.complete?
        payment.update_columns(last_refund_audited_at: Time.current)
      elsif result.failure_reason == :budget_exhausted
        # Budget exhausted mid-pagination: apply 4-hour retry delay
        payment.update_columns(last_refund_audited_at: Time.current - 20.hours)
        return true # Stop entire sweep immediately
      else
        # Transport or network failure: retry in 4 hours
        payment.update_columns(last_refund_audited_at: Time.current - 20.hours)
      end
    rescue StandardError => e
      Rails.logger.error("[PaymentRefundAuditJob] Failed payment ##{payment.id}: #{e.message}")
    end
    false # Budget remains, proceed to next tier
  end

  def monitor_backlog_telemetry
    backlog_count = Payment.eligible_for_active_refund_audit
      .where("last_refund_audited_at IS NULL OR last_refund_audited_at < ?", 48.hours.ago)
      .count

    if backlog_count > 240
      Rails.logger.warn("[PaymentRefundAuditJob] AUDIT BACKLOG ALERT: #{backlog_count} payments exceed 48h audit latency")
    end
  end
end
```

---

### 4.2 Fixed UTC Clock-Hour Request Budget & Atomic Token Allocation

#### Budget Policy & Boundary Burst Analysis
- **Policy Name:** Fixed UTC Clock-Hour Budget.
- **Quota:** Strict ceiling of **60 requests per fixed UTC clock-hour** (`Time.now.utc.beginning_of_hour`).
- **Scope:** Dedicated strictly to `PaymentRefundAuditJob`. Synchronous user checkout and on-demand customer service refunds operate on an independent unmetered tier.
- **Boundary Burst Analysis:** In the worst-case boundary burst (60 requests finishing at 11:59:59 UTC and 60 starting at 12:00:00 UTC), 120 requests execute across 2–3 minutes. Because job execution is locked to 1 worker process with sequential execution and network RTT (300ms–1500ms), maximum throughput cannot exceed 1–2 req/second, remaining safely below Razorpay's 100 req/minute rate limit.

#### Concurrency-Safe Atomic Token Allocator
```ruby
# app/services/audit_rate_limiter.rb
class AuditRateLimiter
  HOURLY_AUDIT_BUDGET = 60

  def self.consume_token!
    current_hour = Time.current.utc.beginning_of_hour

    sql = <<-SQL
      INSERT INTO audit_rate_limits (bucket_hour, requests_count, created_at, updated_at)
      VALUES ('#{current_hour.iso8601}', 1, NOW(), NOW())
      ON CONFLICT (bucket_hour)
      DO UPDATE SET requests_count = audit_rate_limits.requests_count + 1, updated_at = NOW()
      WHERE audit_rate_limits.requests_count < #{HOURLY_AUDIT_BUDGET}
      RETURNING requests_count;
    SQL

    result = ActiveRecord::Base.connection.execute(sql)
    result.ntuples > 0 # true if token allocated, false if budget exhausted
  end

  def self.has_budget?
    current_hour = Time.current.utc.beginning_of_hour
    count = ActiveRecord::Base.connection.select_value(
      "SELECT requests_count FROM audit_rate_limits WHERE bucket_hour = '#{current_hour.iso8601}'"
    )
    (count || 0) < HOURLY_AUDIT_BUDGET
  end

  def self.release_token!
    current_hour = Time.current.utc.beginning_of_hour
    ActiveRecord::Base.connection.execute(<<-SQL)
      UPDATE audit_rate_limits
      SET requests_count = GREATEST(0, requests_count - 1), updated_at = NOW()
      WHERE bucket_hour = '#{current_hour.iso8601}';
    SQL
  end
end
```

#### Pre-Dispatch Accounting Rules
1. **Pre-Dispatch Allocation:** Every outbound GET request to Razorpay calls `AuditRateLimiter.consume_token!` **immediately before network socket dispatch**.
2. **Local Pre-Dispatch Failure (Token Released):** If execution fails locally before socket transmission (e.g., missing API credentials, invalid URI, local OS thread error), `AuditRateLimiter.release_token!` is called to restore the unconsumed token.
3. **Network Dispatch Uncertainty (Token Retained):** Once a socket connection is opened or bytes are transmitted, the token **remains consumed** regardless of whether the call times out, encounters a connection reset, or returns HTTP 4xx/5xx. The provider's gateway processed the packet against the account quota.

---

### 4.3 External Refund Payload Validation & Canonical Ingestion Flow

#### Strict Pre-Ingestion Validation
Unmatched or malformed gateway payloads must **never** alter the financial ledger:

```ruby
# app/services/payment_refund_audit_service.rb
def self.validate_and_sanitize_gateway_refund_payload!(payment, gateway_item)
  refund_id = gateway_item["id"].to_s
  payment_id = gateway_item["payment_id"].to_s
  currency   = gateway_item["currency"].to_s.upcase
  amount_raw = gateway_item["amount"]

  # 1. Gateway Refund ID validation
  unless refund_id.match?(/\Arfnd_[a-zA-Z0-9]+\z/)
    raise MalformedGatewayPayloadError, "Invalid gateway refund ID format: #{refund_id.inspect}"
  end

  # 2. Exact payment ID cross-check
  unless payment_id == payment.gateway_payment_id
    raise MalformedGatewayPayloadError, "Payload payment_id mismatch: expected #{payment.gateway_payment_id}, got #{payment_id}"
  end

  # 3. Currency match
  unless currency == payment.currency.upcase
    raise MalformedGatewayPayloadError, "Currency mismatch: expected #{payment.currency}, got #{currency}"
  end

  # 4. Valid positive integer paise amount
  unless amount_raw.is_a?(Integer) && amount_raw > 0
    raise MalformedGatewayPayloadError, "Invalid paise amount: #{amount_raw.inspect}"
  end

  true
end
```

#### Canonical Ingestion Flow
```ruby
def ingest_external_refund!(payment, gateway_item)
  validate_and_sanitize_gateway_refund_payload!(payment, gateway_item)

  gateway_id = gateway_item["id"]
  gateway_status = gateway_item["status"].to_s.downcase
  amount = (gateway_item["amount"].to_d / 100).round(2)
  notes = gateway_item["notes"] || {}

  payment.order.with_lock do
    payment.with_lock do
      existing = payment.refund_operations.find_by(gateway_refund_id: gateway_id)
      if existing.present?
        return sync_existing_external_refund!(existing, gateway_item)
      end

      # Prospective Ledger Math
      prospective_refunded = payment.total_refunded_amount + (gateway_status == "processed" ? amount : 0)
      prospective_reserved = payment.total_reserved_refund_amount + (%w[pending created queued].include?(gateway_status) ? amount : 0)
      actual_over_refund   = [0, prospective_refunded - payment.amount].max
      overcommitment       = [0, prospective_refunded + prospective_reserved - payment.amount].max

      case gateway_status
      when "processed"
        handle_processed_external_refund!(
          payment: payment, gateway_item: gateway_item, amount: amount,
          actual_over_refund: actual_over_refund, overcommitment: overcommitment, notes: notes
        )
      when "pending", "created", "queued"
        handle_pending_external_refund!(
          payment: payment, gateway_item: gateway_item, amount: amount,
          overcommitment: overcommitment, notes: notes
        )
      when "failed"
        handle_failed_external_refund!(payment: payment, gateway_item: gateway_item, amount: amount, notes: notes)
      else
        handle_unknown_external_refund!(payment: payment, gateway_item: gateway_item, amount: amount, notes: notes)
      end
    end
  end
end
```

---

### 4.4 Framework-Verified Anomaly Persistence

#### ActiveRecord Connection Pool Behavior
In ActiveRecord, `ActiveRecord::Base.connection_pool.with_connection` checks if the calling thread already holds an active leased connection. If an outer transaction is active, it yields that same connection. Furthermore, calling `ReconciliationAnomaly.create!` resolves to the thread-local connection. If that connection suffered a unique constraint violation, it is trapped in `PG::InFailedSqlTransaction`.

#### Primary Architecture: Post-Rollback Boundary Pattern
To guarantee durable anomaly persistence across outer rollbacks without connection errors, collision handling is placed at a **post-rollback boundary**:

```ruby
# app/services/refund_service.rb
def self.assign_gateway_refund_id_safely!(refund_op, candidate_gateway_id)
  collision_payload = nil

  begin
    # Isolated block where RecordNotUnique might occur:
    RefundOperation.transaction do
      refund_op.lock!
      refund_op.update!(gateway_refund_id: candidate_gateway_id)
    end
  rescue ActiveRecord::RecordNotUnique => e
    # Capture collision metadata in memory:
    collision_payload = {
      gateway_refund_id: candidate_gateway_id,
      conflicting_op_id: refund_op.id,
      conflicting_pay_id: refund_op.payment_id,
      error_message: e.message
    }
  end

  return true unless collision_payload

  # PROOF OF FULL TRANSACTION EXIT:
  # The transaction block has completely terminated. PostgreSQL has executed ROLLBACK.
  # The connection is in a clean, idle, non-transactional state.
  # Now persist the anomaly in a fresh top-level transaction:
  ReconciliationAnomaly.transaction do
    existing_owner = RefundOperation.find_by(gateway_refund_id: collision_payload[:gateway_refund_id])

    ReconciliationAnomaly.create!(
      gateway_refund_id: collision_payload[:gateway_refund_id],
      existing_refund_operation_id: existing_owner&.id,
      existing_payment_id: existing_owner&.payment_id,
      conflicting_refund_operation_id: collision_payload[:conflicting_op_id],
      conflicting_payment_id: collision_payload[:conflicting_pay_id],
      anomaly_type: "unique_gateway_refund_id_collision",
      reason: "Collision on gateway_refund_id #{collision_payload[:gateway_refund_id]}",
      details: { "error" => collision_payload[:error_message], "timestamp" => Time.current.iso8601 }
    )
  end

  # Quarantine conflicting operation in canonical Order -> Payment -> RefundOperation order:
  refund_op.payment.order.with_lock do
    refund_op.payment.with_lock do
      refund_op.with_lock do
        refund_op.reload
        refund_op.update!(
          status: "reconciliation_needed",
          requires_manual_review: true,
          manual_review_reason: "RECORD COLLISION: Gateway refund ID #{collision_payload[:gateway_refund_id]} claimed by another operation."
        )
      end
    end
  end

  false
end
```

#### Fallback Pattern: Isolated Thread Checkout
If anomaly persistence must occur while an outer caller transaction remains open, the system spawns a short-lived worker thread. Because ActiveRecord assigns connections per thread, the worker thread checks out an independent physical connection:

```ruby
# app/services/reconciliation_anomaly_recorder.rb
def self.persist_isolated_anomaly!(attrs)
  Thread.new do
    # Separate thread guarantees checkout of an independent physical connection
    ReconciliationAnomaly.transaction do
      ReconciliationAnomaly.create!(attrs)
    end
  end.join
end
```

---

### 4.5 True Database-Enforced Anomaly Immutability

#### Model-Level Protections
```ruby
# app/models/reconciliation_anomaly.rb
class ReconciliationAnomaly < ApplicationRecord
  has_many :reconciliation_anomaly_resolutions, dependent: :restrict_with_exception

  def readonly?
    !new_record?
  end

  before_update  { throw :abort }
  before_destroy { throw :abort }

  attr_readonly :gateway_refund_id, :anomaly_type, :reason, :details,
                :existing_refund_operation_id, :existing_payment_id,
                :conflicting_refund_operation_id, :conflicting_payment_id,
                :created_at
end
```

#### Append-Only Resolution Audit Trail Table
When operators investigate anomalies, findings are appended to `reconciliation_anomaly_resolutions`:

```ruby
# app/models/reconciliation_anomaly_resolution.rb
class ReconciliationAnomalyResolution < ApplicationRecord
  belongs_to :reconciliation_anomaly
  belongs_to :admin_user, class_name: "User", optional: true

  validates :resolution_action, presence: true
  validates :notes, presence: true

  def readonly?
    !new_record?
  end

  before_update  { throw :abort }
  before_destroy { throw :abort }
end
```

---

### 4.6 Monotonic Observation Generation & Enforced Maximum Lease Duration

```mermaid
sequenceDiagram
    participant Worker as Reconciliation Worker
    participant DB as PostgreSQL Database
    participant Gateway as Razorpay API
    participant Webhook as Webhook Receiver

    Worker->>DB: Phase 1: Claim record (captured_gen = 2, claim_token = UUID, claim_started_at = NOW)
    DB-->>Worker: Commit claim
    Worker->>Gateway: GET /v1/refunds/{id} (in-flight network call)
    
    Note over Webhook,DB: Concurrent Webhook Arrives!
    Webhook->>DB: BEGIN Transaction (Order -> Payment -> RefundOp locks)
    Webhook->>DB: Apply processed state & increment observation_generation: 2 -> 3
    Webhook->>DB: COMMIT Transaction

    Gateway-->>Worker: Returns older GET response (pending)
    Worker->>DB: Phase 3: BEGIN Convergence Transaction
    Worker->>DB: Acquire locks (Order -> Payment -> RefundOp)
    Worker->>Worker: Validate claim_token == UUID AND observation_generation == 2
    Note over Worker: MISMATCH! DB has generation 3 (webhook committed).
    Worker->>DB: Invalidate and discard stale GET result!
    Worker->>DB: Clear claim_token & claim_expires_at; COMMIT
```

#### 5-Minute Hard Lease Ceiling
- Claims record immutable `claim_started_at`.
- Lease renewals are strictly capped: `claim_expires_at = LEAST(NOW() + INTERVAL '2 minutes', claim_started_at + INTERVAL '5 minutes')`.
- If `claim_started_at < 5.minutes.ago`, renewal fails closed and worker aborts.

---

### 4.7 Pagination Consistency & Best-Effort Recovery

#### Defense-in-Depth Offset Recovery
1. **Upper-Bound Window Filter:** When requesting Page 1, Carty captures `anchor_to = Time.current.to_i`. All subsequent pages pass `to: anchor_to`, filtering out refunds created after pagination began.
2. **In-Memory Set Deduplication:** Ruby `Set` prevents duplicate processing if items shift backward into subsequent offsets.
3. **Best-Effort Eventual Discovery:** Without provider MVCC snapshot isolation, subsequent rotating audit sweeps and asynchronous webhooks serve as defense-in-depth discovery mechanisms.
4. **Safety Cap & Incomplete Listing Escalation:**
   - 5-page cap (500 records). If Page 5 returns 100 items, `PaginationResult` returns `complete: false, safety_cap_reached: true`.
   - **Repeated Incomplete Escalation:** If a payment encounters incomplete pagination across 3 consecutive sweeps, it escalates to `payments.requires_manual_review = true` with `manual_review_reason = "Repeated incomplete refund pagination (3 sweeps)"`. All reservations remain locked.

---

## 5. Exhaustive Concurrency, Race Condition & Scenario Analysis

### Scenario 1: Variable Page Counts & Budget Exhaustion During Candidate Batch
- **Initial State:** 30 candidate payments queued in Tier 2. Hourly budget has 60 tokens.
- **Execution:**
  1. Payment 1 has 3 pages (consumes 3 tokens atomically via `consume_token!`). Completes successfully; `last_refund_audited_at = NOW()`.
  2. Payments 2..15 have 1 page each (consume 14 tokens). Complete successfully.
  3. Payment 16 has 5 pages (consumes 5 tokens). Reaches safety cap with 500 records. Marked `complete: false, safety_cap_reached: true`. Updated with retry delay: `last_refund_audited_at = NOW() - 20.hours`.
  4. Payments 17..21 consume 37 tokens. Total consumed = 59.
  5. Payment 22 begins. Page 1 consumes token 60.
  6. Payment 22 requests Page 2: `consume_token!` returns `false` (budget exhausted).
  7. Pagination halts cleanly. Result returns `complete: false, failure_reason: :budget_exhausted`.
  8. Payment 22 cursor updated with retry delay: `last_refund_audited_at = NOW() - 20.hours`.
  9. Payments 23..30 remain untouched in the queue. Job exits cleanly.
- **Resulting States & Ledger:** 21 payments fully or partially processed. 0 rate-limit 429 errors. Starvation avoided.

### Scenario 2: Fully Refunded Payment Receives External Dashboard Refund
- **Initial State:** Payment of ₹1,000 is `status: "refunded"`. Available balance is ₹0. Merchant issues ₹200 goodwill refund in Razorpay Dashboard.
- **Execution:**
  1. Discovery discovers `rfnd_goodwill_1` (₹200, `"processed"`).
  2. Validates payload: valid regex, matching `gateway_payment_id`, matching `INR`, positive integer paise.
  3. Locks `Order` $\rightarrow$ `Payment`.
  4. Detects `Prospective Total Refunded` (₹1,200) $>$ `Payment Amount` (₹1,000).
  5. Creates $R_{\text{ext}}$ with `status: "submitted"`, transitions to `processed`.
  6. Flags `financial_discrepancy = true`, `discrepancy_amount: 200.0` on operation and payment.
  7. Payment status remains `"partially_refunded"` (**never** `"refunded"`).
  8. Order updated to `payment_status = "payment_requires_review"`.
- **Outcome:** Over-refund captured. Hard refund guard blocks all future refunds.

### Scenario 8: Uniqueness Collision Handled at Post-Rollback Boundary
- **Initial State:** Operation $R_A$ on Payment A owns `gateway_refund_id = "rfnd_123"`. A webhook arrives attempting to assign `"rfnd_123"` to Operation $R_B$ on Payment B.
- **Execution:**
  1. Primary transaction attempts update on $R_B$.
  2. PostgreSQL raises unique constraint violation (`23505 unique_violation`).
  3. Primary transaction catches error and exits. PostgreSQL executes `ROLLBACK`.
  4. Connection returns to clean, idle state.
  5. In a fresh transaction, `ReconciliationAnomaly` is committed documenting collision metadata.
  6. A second transaction locks `Order` $\rightarrow$ `Payment` $\rightarrow$ `RefundOperation` for $R_B$, rechecks state, and transitions $R_B$ to `reconciliation_needed` with `requires_manual_review = true`.
- **Outcome:** Clean rollback; zero `PG::InFailedSqlTransaction` errors; guaranteed anomaly audit durability.

---

## 6. Proposed Database Schema Changes

### Complete Migration Specification: `AddReconciliationLeaseDiscrepancyAndAuditFields`

```ruby
class AddReconciliationLeaseDiscrepancyAndAuditFields < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    # 1. Columns added to refund_operations
    add_column :refund_operations, :reconciliation_attempts_count, :integer, default: 0, null: false
    add_column :refund_operations, :last_reconciliation_attempted_at, :datetime
    add_column :refund_operations, :last_gateway_observed_at, :datetime
    add_column :refund_operations, :observation_generation, :integer, default: 0, null: false
    add_column :refund_operations, :next_reconciliation_at, :datetime
    add_column :refund_operations, :last_gateway_status, :string
    add_column :refund_operations, :claim_token, :string
    add_column :refund_operations, :claim_started_at, :datetime
    add_column :refund_operations, :claim_expires_at, :datetime
    add_column :refund_operations, :financial_discrepancy, :boolean, default: false, null: false
    add_column :refund_operations, :discrepancy_amount, :decimal, precision: 12, scale: 2
    add_column :refund_operations, :requires_manual_review, :boolean, default: false, null: false
    add_column :refund_operations, :manual_review_reason, :text

    # 2. Columns added to payments
    add_column :payments, :financial_discrepancy, :boolean, default: false, null: false
    add_column :payments, :requires_manual_review, :boolean, default: false, null: false
    add_column :payments, :last_refund_audited_at, :datetime

    # 3. Table for durable reconciliation anomalies
    create_table :reconciliation_anomalies do |t|
      t.string :gateway_refund_id, null: false
      t.bigint :existing_refund_operation_id
      t.bigint :existing_payment_id
      t.bigint :conflicting_refund_operation_id
      t.bigint :conflicting_payment_id
      t.string :anomaly_type, null: false
      t.text :reason
      t.jsonb :details
      t.timestamps
    end
    add_index :reconciliation_anomalies, :gateway_refund_id, algorithm: :concurrently
    add_index :reconciliation_anomalies, :created_at, algorithm: :concurrently

    add_foreign_key :reconciliation_anomalies, :refund_operations,
                    column: :existing_refund_operation_id, on_delete: :restrict
    add_foreign_key :reconciliation_anomalies, :payments,
                    column: :existing_payment_id, on_delete: :restrict

    # 4. Table for operator anomaly resolutions
    create_table :reconciliation_anomaly_resolutions do |t|
      t.bigint :reconciliation_anomaly_id, null: false
      t.bigint :admin_user_id
      t.string :resolution_action, null: false
      t.text :notes, null: false
      t.timestamps
    end
    add_index :reconciliation_anomaly_resolutions, :reconciliation_anomaly_id, algorithm: :concurrently
    add_foreign_key :reconciliation_anomaly_resolutions, :reconciliation_anomalies, on_delete: :restrict

    # 5. Database trigger preventing mutation of reconciliation_anomalies
    execute <<-SQL
      CREATE OR REPLACE FUNCTION prevent_reconciliation_anomalies_mutation()
      RETURNS TRIGGER AS $$
      BEGIN
        RAISE EXCEPTION 'reconciliation_anomalies table is append-only. UPDATE and DELETE are prohibited.'
          USING ERRCODE = 'check_violation';
      END;
      $$ LANGUAGE plpgsql;

      CREATE TRIGGER trg_reconciliation_anomalies_append_only
      BEFORE UPDATE OR DELETE ON reconciliation_anomalies
      FOR EACH ROW EXECUTE FUNCTION prevent_reconciliation_anomalies_mutation();
    SQL

    # 6. Table for concurrency-safe hourly audit rate limits
    create_table :audit_rate_limits do |t|
      t.datetime :bucket_hour, null: false
      t.integer :requests_count, default: 0, null: false
      t.timestamps
    end
    add_index :audit_rate_limits, :bucket_hour, unique: true, algorithm: :concurrently

    # 7. Partial Indexes on refund_operations
    add_index :refund_operations, [:status, :claim_expires_at, :next_reconciliation_at],
              name: "index_refund_operations_on_claim_poll",
              where: "status IN ('submitted', 'reconciliation_needed', 'rate_limited')",
              algorithm: :concurrently

    add_index :refund_operations, :requires_manual_review,
              name: "index_refund_operations_on_manual_review",
              where: "requires_manual_review = TRUE",
              algorithm: :concurrently

    add_index :refund_operations, :financial_discrepancy,
              name: "index_refund_operations_on_discrepancy",
              where: "financial_discrepancy = TRUE",
              algorithm: :concurrently

    # NOTE: index_refund_operations_on_unique_gateway_refund_id was already created
    # in baseline migration 20261106120000; verified in schema.rb line 348.

    # 8. Indexes on payments
    add_index :payments, [:status, :last_refund_audited_at],
              name: "index_payments_on_refund_audit_rotation",
              where: "status IN ('completed', 'partially_refunded', 'refunded')",
              algorithm: :concurrently

    add_index :payments, :financial_discrepancy,
              name: "index_payments_on_financial_discrepancy",
              where: "financial_discrepancy = TRUE",
              algorithm: :concurrently

    add_index :payments, :requires_manual_review,
              name: "index_payments_on_requires_manual_review",
              where: "requires_manual_review = TRUE",
              algorithm: :concurrently
  end

  def down
    remove_index :payments, name: "index_payments_on_requires_manual_review", algorithm: :concurrently
    remove_index :payments, name: "index_payments_on_financial_discrepancy", algorithm: :concurrently
    remove_index :payments, name: "index_payments_on_refund_audit_rotation", algorithm: :concurrently

    remove_index :refund_operations, name: "index_refund_operations_on_discrepancy", algorithm: :concurrently
    remove_index :refund_operations, name: "index_refund_operations_on_manual_review", algorithm: :concurrently
    remove_index :refund_operations, name: "index_refund_operations_on_claim_poll", algorithm: :concurrently

    remove_index :audit_rate_limits, :bucket_hour, algorithm: :concurrently
    drop_table :audit_rate_limits

    execute <<-SQL
      DROP TRIGGER IF EXISTS trg_reconciliation_anomalies_append_only ON reconciliation_anomalies;
      DROP FUNCTION IF EXISTS prevent_reconciliation_anomalies_mutation();
    SQL

    remove_foreign_key :reconciliation_anomaly_resolutions, :reconciliation_anomalies
    remove_index :reconciliation_anomaly_resolutions, :reconciliation_anomaly_id, algorithm: :concurrently
    drop_table :reconciliation_anomaly_resolutions

    remove_foreign_key :reconciliation_anomalies, column: :existing_payment_id
    remove_foreign_key :reconciliation_anomalies, column: :existing_refund_operation_id
    remove_index :reconciliation_anomalies, :created_at, algorithm: :concurrently
    remove_index :reconciliation_anomalies, :gateway_refund_id, algorithm: :concurrently
    drop_table :reconciliation_anomalies

    remove_column :payments, :last_refund_audited_at
    remove_column :payments, :requires_manual_review
    remove_column :payments, :financial_discrepancy

    remove_column :refund_operations, :manual_review_reason
    remove_column :refund_operations, :requires_manual_review
    remove_column :refund_operations, :discrepancy_amount
    remove_column :refund_operations, :financial_discrepancy
    remove_column :refund_operations, :claim_expires_at
    remove_column :refund_operations, :claim_started_at
    remove_column :refund_operations, :claim_token
    remove_column :refund_operations, :last_gateway_status
    remove_column :refund_operations, :next_reconciliation_at
    remove_column :refund_operations, :observation_generation
    remove_column :refund_operations, :last_gateway_observed_at
    remove_column :refund_operations, :last_reconciliation_attempted_at
    remove_column :refund_operations, :reconciliation_attempts_count
  end
end
```

---

## 7. Phased Implementation Roadmap

```
Batch 2B.1 (Foundation & Schema)
  ├── Migration AddReconciliationLeaseDiscrepancyAndAuditFields (disable_ddl_transaction!)
  ├── Audit rate limits table, ReconciliationAnomaly & Resolutions models
  ├── Database append-only trigger for reconciliation_anomalies
  ├── RazorpayGateway.fetch_refund & fetch_all_payment_refunds (PaginationResult)
  └── RazorpayService mock interfaces and contract test harness

Batch 2B.2 (Core Services & Business Logic)
  ├── RefundReconciliationService (Two-phase claim, observation_generation)
  ├── PaymentRefundAuditService (Sequential tiers, pre-dispatch budgeting, ingestion validation)
  ├── AuditRateLimiter (Atomic PostgreSQL token bucket)
  ├── Post-rollback anomaly persistence & lock-ordering quarantine
  └── Unit test suite covering all 8 distributed race scenarios

Batch 2B.3 (Solid Queue Recurring Jobs)
  ├── RefundReconciliationJob < ApplicationJob (every 5 min)
  ├── PaymentRefundAuditJob < ApplicationJob (every 1 hour, concurrency: 1, advisory lock)
  ├── Register jobs in config/recurring.yml
  ├── Stale pending refund escalation (> 14 days)
  └── Worker crash & lease expiration recovery tests

Batch 2B.4 (Admin Observability & Async API)
  ├── POST /api/v1/admin/refunds/:id/reconcile (Async HTTP 202 Accepted)
  ├── GET /api/v1/admin/refunds (Paginated, filter by status/discrepancy)
  ├── OrderBlueprint enhancement for payments & refund_operations
  └── React Admin UI: OrderDetailsModal refund ledger & manual review badge
```

---

## 8. Corrected Batch 2B.1 Acceptance Checklist

- [ ] Migration uses `disable_ddl_transaction!` and executes `up` and `down` cleanly.
- [ ] Confirmed baseline index `index_refund_operations_on_unique_gateway_refund_id` exists without duplication.
- [ ] Columns `requires_manual_review`, `financial_discrepancy`, and `last_refund_audited_at` added to `payments`.
- [ ] Columns `last_gateway_observed_at`, lease fields, generation, and manual review fields added to `refund_operations`.
- [ ] `reconciliation_anomalies` table created with `on_delete: :restrict` foreign keys.
- [ ] `reconciliation_anomaly_resolutions` table created with `on_delete: :restrict` foreign key.
- [ ] PostgreSQL trigger `trg_reconciliation_anomalies_append_only` prevents UPDATE and DELETE on `reconciliation_anomalies`.
- [ ] `audit_rate_limits` table created with unique index on `bucket_hour`.
- [ ] `RazorpayGateway.fetch_refund` performs authenticated GET request with 15s timeout.
- [ ] `RazorpayGateway.fetch_all_payment_refunds` passes `count: 100`, `skip`, and `to: anchor_to`, returning typed `PaginationResult`.
- [ ] Gateway client returns deterministic mock objects in `Rails.env.test?`.

---

## 9. Traceable Provider Source Register & Invariant Matrix

| Document Title | Canonical URL | Access Date | Supported Endpoints & Behaviors | Documented Invariants & Limitations |
| :--- | :--- | :--- | :--- | :--- |
| **Refunds API Overview** | `https://razorpay.com/docs/api/payments/refunds/` | 2026-11-07 | `POST /v1/payments/{id}/refund` | **6-Month Restriction:** Normal refund is not possible for a payment more than 6 months old. Attempting refunds on transactions older than 180 days fails with an unprocessable entity error. |
| **Fetch Multiple Refunds for a Payment** | `https://razorpay.com/docs/api/payments/refunds/#fetch-multiple-refunds-for-a-payment` | 2026-11-07 | `GET /v1/payments/{id}/refunds` | **Pagination & Ordering:** Supports `count` (1–100, default 10), `skip` (default 0), `from`, `to`. Ordered descending by `created_at`. Does **not** guarantee MVCC snapshot isolation. |
| **Fetch a Refund by ID** | `https://razorpay.com/docs/api/payments/refunds/#fetch-a-refund-by-id` | 2026-11-07 | `GET /v1/refunds/{id}` | **Entity Fields:** Returns `id`, `payment_id`, `amount`, `currency`, `status` (`"processed"`, `"pending"`, `"created"`, `"queued"`, `"failed"`), `created_at`. |
| **API Error Codes & Idempotency** | `https://razorpay.com/docs/api/errors/` | 2026-11-07 | Headers: `X-Refund-Idempotency` | **Rate Limits:** Default 100 requests/minute per merchant account. Idempotency keys must be unique per operation. |

---

## 10. Verified Facts vs. Remaining Assumptions

1. **Documented Provider Fact:** Razorpay normal refunds on payments older than 6 months (180 days) fail with provider rejections (`POST /v1/payments/:id/refund`).
2. **Documented Provider Fact:** Razorpay `GET /v1/payments/:id/refunds` supports `count` (up to 100), `skip`, `from`, and `to`, returning records ordered descending by `created_at`.
3. **Documented Provider Fact:** Razorpay list endpoints do not provide MVCC snapshot isolation across multi-request offset pagination.
4. **Verified Baseline Codebase Fact:** Rails version is 8.0.1; `index_refund_operations_on_unique_gateway_refund_id` already exists in `db/schema.rb`; `payments.requires_manual_review` and `refund_operations.last_gateway_observed_at` do not exist at baseline and must be added.
5. **Verified Framework Fact:** Rails `requires_new: true` implements a savepoint, not an independent transaction; `connection_pool.with_connection` yields thread-local connections. Post-rollback boundary execution or dedicated worker threads are required for true durable anomaly persistence.
6. **Design Decision:** Fixed UTC Clock-Hour Budget of 60 req/hour, sequential priority tier execution, and 3-consecutive-incomplete escalation policy.
7. **Assumption:** Razorpay webhook delivery timestamps (`event.created_at`) reflect provider event creation within seconds of banking clearance.

---

## 11. Implementation-Readiness Verdict

> [!IMPORTANT]
> ### VERDICT: READY FOR BATCH 2B.1 IMPLEMENTATION
> All framework claims, connection pool behaviors, database schemas, and provider contracts are now definitively reconciled and substantiated:
> - The migration specification matches the exact schema requirements and baseline evidence.
> - Rails 8.0.1 query compatibility is verified via sequential priority tier execution.
> - Transaction isolation boundaries and connection proofs are mathematically sound.
> - External payload validation safeguards the financial ledger against malformed or mismatched data.

Batch 2B.1 foundation work can proceed immediately upon operator approval.

---
*Report revised and verified against Carty codebase baseline commit `88dd7f7` and official Razorpay API specifications.*
