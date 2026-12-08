# 📖 Carty — Disaster Recovery Runbook & Operations Manual (OPS-05)

This runbook establishes the official operational standard for backup lifecycle management, offsite replication, cryptographic integrity verification, cold-start disaster recovery, and incident response for Carty ecommerce deployments.

---

## 1. Executive Summary & Recovery Objectives

| Metric | Target | Verified Capability / Tested Scope | Operational Definition |
| :--- | :--- | :--- | :--- |
| **RPO (Recovery Point Objective)** | < 24 hours (Daily) / < 1 hour (Hourly) | **Point-in-Time Consistent Snapshot:** Database snapshot exported inside `REPEATABLE READ` transaction paired with Active Storage file snapshot. | Target maximum acceptable data loss age. Determined by backup schedule frequency, upload latency, and time since last successful offsite replication. |
| **RTO (Recovery Time Objective)** | < 30 minutes (Cold Start Target) | **Test Suite Drill Measurement:** a few seconds (containerized test environment with a synthetic seed schema and test storage blobs). The drill fails above 30 s locally (`BACKUP_DRILL_RTO_SECONDS`, 90 s on the slower GitHub runners). | Target maximum duration to restore full service from cold start. Production RTO is constrained by network transfer bandwidth, database size, and disk I/O. |
| **Cipher Suite** | AES-256-GCM | Authenticated Encryption with Associated Data (AEAD) with unique 96-bit random IV and 128-bit authentication tag prepended per archive. | Cryptographic confidentiality and tamper resistance. Any modification or truncation causes immediate failure before restore. |
| **Integrity Gate** | Cryptographic Manifest | Encrypted manifest (`carty_manifest_<timestamp>.json.enc`) recording key fingerprint, ciphertext SHA-256, and plaintext SHA-256 for all artifacts. | Pre-flight authentication gate. Guarantees database and storage artifacts belong to the same point-in-time run and prevents archive substitution. |
| **Offsite Transport** | Amazon S3 / S3-Compatible | Native AWS SDK for Ruby (`aws-sdk-s3`), supporting chunked streaming, automatic multipart uploads (>15MB), retries, and custom endpoints (MinIO/R2). | Provider-isolated offsite replication preserving credential least-privilege. |

### 1.1 Critical Operational Distinctions

To avoid operational confusion during incidents, the following recovery concepts are strictly distinguished:

1. **Snapshot Consistency (Point-in-Time Synchronicity):**
   The internal mathematical guarantee that the PostgreSQL logical dump and Active Storage files reflect the exact same instant in application state. Captured via `pg_export_snapshot()` in a `REPEATABLE READ` transaction held open during storage snapshotting.
2. **Backup Frequency:**
   The recurring interval at which automated backups are scheduled (e.g. daily at 02:00 UTC or hourly).
3. **Latest Successful Offsite Upload Time:**
   The wall-clock timestamp when all 3 artifacts (`.sql.gz.enc`, `.tar.gz.enc`, and `.json.enc`) were successfully uploaded to the offsite S3 bucket and verified.
4. **Actual Recoverable Data Age ($T_{\text{disaster}} - T_{\text{backup}}$):**
   The true quantity of unrecoverable data at the moment of failure. If the backup runs once daily at 02:00 UTC and disaster strikes at 23:00 UTC, the recoverable data age is **21 hours**, regardless of how quickly the database snapshot was captured.
5. **Verified versus Unverified RTO/RPO Expectations:**
   - **Verified Capabilities (Automated Test Suite Drills):** RTO has been verified in containerized local test environments at a few seconds (the test fails above 30 s locally and 90 s in CI) for database restoration, Active Storage extraction, schema migration validation, and exhaustive disk blob verification across hundreds of synthetic assets. RPO is mathematically synchronous at the instant the point-in-time snapshot transaction commits.
   - **Unverified Production Factors:** Test drill timings do **not** represent production RTO. Production RTO is constrained by:
     - Remote network egress/ingress bandwidth (downloading multi-gigabyte S3 archives).
     - Storage volume disk I/O throughput.
     - Production PostgreSQL index rebuild time and catalog size during `pg_restore`.
     - Active database connection termination and application worker re-initialization.
6. **Known Limitations of Local-Only Backups:**
   - **Single-Point-of-Failure Disk Exposure:** Storing backups exclusively on the local host filesystem (`BACKUP_DIR`) provides no protection against hardware host loss, volume corruption, physical server destruction, or hypervisor eviction. Remote offsite replication (Phase C) is mandatory for true disaster resilience.
   - **Concurrency Boundaries:** Concurrency locks rely on kernel `flock` and atomic filesystem markers on the local host. They prevent concurrent operations on the same server, but do not provide multi-host distributed locking.

---

## 2. Cryptographic Key Management & Break-Glass Escrow

### 2.1 The Principle of Key Independence
> [!CRITICAL]
> **Encryption keys must NEVER be stored on the backup target host or uploaded into offsite backup buckets.**
> If the deployment host and backup bucket are compromised simultaneously, independent key escrow guarantees that the attacker cannot decrypt database records or customer PII.

### 2.2 Required Key Set
Every Carty instance relies on the following secrets, which must be vaulted independently:
1. `BACKUP_ENCRYPTION_KEY`: Master symmetric key (32 bytes hex) used to encrypt database dumps, file archives, and manifests.
2. `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`: Rails Active Record Encryption key (no columns are encrypted at present; payment credentials live only in the environment, see item 7).
3. `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`: Rails deterministic encryption key.
4. `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`: Rails key derivation salt.
5. `SECRET_KEY_BASE` & `JWT_SECRET_KEY`: Web application session and authentication signing keys.
6. `POSTGRES_PASSWORD`: Database superuser password.
7. `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`: the client's Razorpay credentials. They exist only in the deployment environment (never in the database), so they must be vaulted here to restore payments.

### 2.3 Key Escrow & Break-Glass Procedure
1. **Primary Escrow:** All keys must be saved in an organization-level secrets manager (e.g. 1Password for Teams, Bitwarden Secrets Manager, AWS Secrets Manager, or HashiCorp Vault).
2. **Key Fingerprint Verification:**
   Before initiating a multi-gigabyte restoration, verify that your local decryption key matches the backup key without exposing the secret:
   ```bash
   BACKUP_ENCRYPTION_KEY="<vaulted-key>" ruby script/backup_crypto.rb fingerprint
   ```
   Compare the 16-character hexadecimal fingerprint against the `key_fingerprint` field recorded in the backup manifest.

---

## 3. Backup Architecture & Consistency Modes

### 3.1 Artifact Structure & Directory Layout
Every backup run creates an atomic, paired artifact trio stored in `/rails/backups/`:
```
/rails/backups/
├── carty_backup_20261025_020000.sql.gz.enc     # PostgreSQL dump (pg_dump -Fc, gzip compressed, AES-256-GCM encrypted)
├── carty_storage_20261025_020000.tar.gz.enc    # Active Storage attachments (tar.gz compressed, AES-256-GCM encrypted)
└── carty_manifest_20261025_020000.json.enc     # Cryptographic manifest (JSON descriptor, AES-256-GCM encrypted)
```

> [!IMPORTANT]
> **Canonical Backup & Storage Directory Layout (FIND-ADV-01 Remediation)**
> In production deployments, Active Storage attachments and local backup archives reside on completely separate volumes:
> - **Active Storage Root (`STORAGE_DIR`):** `/rails/storage` (mounted from named Docker volume `rails_storage_prod`).
> - **Local Backup Directory (`BACKUP_DIR`):** `/rails/backups` (mounted from dedicated named Docker volume `rails_backups_prod`).
> 
> **Why Directory & Volume Separation is Strictly Enforced:**
> 1. In Linux containers, volume mount points like `/rails/storage` cannot be renamed (the kernel returns `EBUSY: Device or resource busy`).
> 2. If `BACKUP_DIR` were nested inside `STORAGE_DIR` (e.g. `/rails/storage/backups`), any pre-restore quarantine, directory replacement, or rollback purge (`rm -rf`) on the storage directory would inadvertently move or permanently delete all local backup archives!
> 3. The implementation strictly validates paths using canonical path resolution (`paths_overlap`). It refuses to run if `BACKUP_DIR` is nested inside `STORAGE_DIR` or vice-versa, preventing destructive operations before they begin.
> 
> **Required Docker Volume Configuration (`docker-compose.prod.yml`):**
> ```yaml
> services:
>   backend:
>     volumes:
>       - rails_storage_prod:/rails/storage
>       - rails_backups_prod:/rails/backups
> 
> volumes:
>   postgres_data_prod:
>   rails_storage_prod:
>   rails_backups_prod:
> ```

### 3.2 Safe Migration Procedure for Legacy Backup Archives
If migrating from an earlier Carty deployment where archives were saved inside `/rails/storage/backups/`, follow this safe, explicit migration procedure:

1. **Verify Volume Configuration:**
   Ensure `docker-compose.prod.yml` includes the `rails_backups_prod:/rails/backups` volume mount under `backend` and under top-level `volumes`.
2. **Create New Backup Directory on Dedicated Volume:**
   ```bash
   docker compose -f docker-compose.prod.yml exec backend mkdir -p /rails/backups
   docker compose -f docker-compose.prod.yml exec backend chmod 700 /rails/backups
   ```
3. **Copy (Do NOT Move) Existing Archives:**
   ```bash
   docker compose -f docker-compose.prod.yml exec backend bash -c 'cp -p /rails/storage/backups/* /rails/backups/ 2>/dev/null || true'
   ```
4. **Verify Archives in the New Location:**
   Compare the checksums of the two copies. It prints `all archives match`, or names the file that differs:
   ```bash
   docker compose -f docker-compose.prod.yml exec backend bash -c 'cd /rails/storage/backups && sha256sum * > /tmp/legacy.sha && cd /rails/backups && sha256sum -c --quiet /tmp/legacy.sha && echo "all archives match"'
   ```
   Then run the non-destructive pipeline check (`db_backup_restore.sh verify`, section 9) to confirm the tooling still works with the new location.
5. **Safely Remove Legacy Copy Only After Verification:**
   Only after verifying that the archives in `/rails/backups/` are intact and operational, remove the legacy directory to reclaim storage:
   ```bash
   docker compose -f docker-compose.prod.yml exec backend rm -rf /rails/storage/backups
   ```

### 3.3 Consistency Modes: Online vs. Quiesced
Carty supports two operational backup modes controlled by `BACKUP_MODE`:

#### Mode A: Online Snapshot (`BACKUP_MODE=online` — Default)
- **Mechanism:** PostgreSQL snapshot is exported using `pg_export_snapshot()` in a `REPEATABLE READ` transaction. While the transaction is held open, Active Storage files are snapshotted via hardlinks (`cp -al`).
- **Guarantees:** Completed uploads whose metadata is committed in PostgreSQL are frozen and immutable. If files are deleted or replaced in live storage, hardlinks preserve the data blocks.
- **Limitation:** Hardlinks share disk inodes with live files. If an upload is actively streaming data blocks to disk during `cp -al`, subsequent writes to that open file descriptor modify the hardlinked snapshot blocks.

#### Mode B: Strict Quiesced Snapshot (`BACKUP_MODE=quiesced`)
Use this mode prior to major version upgrades, database migrations, or financial audits to achieve 100% mathematical consistency:
1. **Pause Ingress Traffic:**
   ```bash
   docker compose -f docker-compose.prod.yml stop frontend
   ```
2. **Drain Background Workers & In-Flight HTTP Requests:**
   ```bash
   docker compose -f docker-compose.prod.yml stop -t 30 worker backend
   ```
   *Verification:* Ensure both containers exited with code 0 and the worker's logs contain no unhandled job termination errors.
3. **Run Backup Container:**
   ```bash
   docker compose -f docker-compose.prod.yml run --rm \
     -e BACKUP_MODE=quiesced \
     backend /rails/script/db_backup_restore.sh backup
   ```
4. **Resume Services:**
   ```bash
   docker compose -f docker-compose.prod.yml up -d
   ```

### 3.4 Concurrency Control: Mutual Exclusion Locking
Carty enforces local mutual exclusion across all backup, restore, and cutover operations:
- **Scope:** At startup, `db_backup_restore.sh backup` and `db_backup_restore.sh restore` acquire an exclusive lock targeting the specific database (`.restore_cutover_${DB_NAME}.lock`).
- **Mechanism:** Uses kernel-managed advisory locking (`flock` on dedicated file descriptor 200). On platforms without `flock`, falls back to atomic directory lock (`.lock_d`) with PID verification.
- **Race Condition Prevention:** Lock release never unlinks the lock file from disk (`release_cutover_lock`). Deleting locked files in POSIX introduces race conditions where concurrent processes open and lock separate inodes. Retaining the lock file ensures all callers lock against the exact same inode.
- **Mutual Exclusion:** Prevents concurrent backup runs from creating conflicting snapshots, and blocks restore or rollback while a backup is actively capturing data.

### 3.5 Retention Policy & Operational Hygiene
Retention is automatically evaluated locally at the conclusion of every successful backup run:
- **Rolling Window (`RETENTION_DAYS` — default 7):** Local archives older than `${RETENTION_DAYS}` are pruned to conserve disk capacity.
- **Zero-Backup State Prevention (Guaranteed Newest Set Preservation):** A major risk of naive rolling expiration is that if backups are paused or cron fails for longer than `RETENTION_DAYS`, a subsequent backup run or cleanup could purge the only surviving backup copy. Carty explicitly identifies the newest valid backup set (`latest_db_archive`) and preserves it, regardless of its age, ensuring a valid restore point is always available.
- **Stale Temporary Artifact Cleanup:** Failed or interrupted runs (e.g. process SIGKILL, host power loss) leave behind temporary staging directories or partial downloads. The retention engine automatically prunes:
  - Orphaned staging directories (`.staging_*`) older than 24 hours.
  - Interrupted restore extracts (`tmp_restore_*`) older than 24 hours.
  - Partial cutover state atomic writes (`.restore_cutover_*.state.tmp.*`) older than 24 hours.

### 3.6 Manually Supplied Archive Path Validation (FIND-ADV-03 Remediation)

When performing manual restores with user-specified archive file paths (e.g. `restore <db_archive> [storage_archive] [manifest_archive]`), the restore command accepts arbitrary paths. Even when `BACKUP_DIR` and `TARGET_STORAGE_DIR` are configured on separate volumes, an operator or script could supply archive paths located inside the storage tree:

```bash
# Dangerous invocation scenario mitigated by FIND-ADV-03:
restore /rails/storage/custom_archives/archive.sql.gz.enc /rails/storage/custom_archives/storage.tar.gz.enc
```

#### Self-Destruction Risk:
During a storage cutover or failure rollback, Carty quarantines existing storage contents into `.prerestore_$$` (or `_prerestore_$$`), replaces the storage directory with staging assets, and purges the quarantine directory on commit or failure. If source archives reside inside the target storage tree, **the restore would destroy its own source archives** during storage cutover or rollback cleanup.

#### Strict Validation Gates (`validate_archive_input`):
Carty validates all restore inputs canonically before acquiring locks, opening database connections, or touching filesystems:

1. **User-Supplied Input Paths Validated:**
   - Database encrypted archive (`$1`) — Mandatory regular file.
   - Storage encrypted archive (`$2`) — Mandatory regular file when storage restore is requested.
   - Manifest encrypted archive (`$3` or automatically discovered `carty_manifest_${ts}.json.enc`) — Verified before manifest processing.
   - Destination directory for `download` — Validated against `STORAGE_DIR` and `TARGET_STORAGE_DIR`.

2. **Bidirectional Storage Overlap Prevention:**
   - Any archive path overlapping `TARGET_STORAGE_DIR` or live `STORAGE_DIR` in either direction (ancestor, descendant, or exact match) is strictly rejected with a critical safety error.
   - Any archive path overlapping storage staging (`*_staging_*`, `*/.staging_*`) or quarantine (`*_prerestore_*`, `*/.prerestore_*`) trees is rejected.

3. **Protected Backup Path Overlap Prevention:**
   - Archive paths overlapping active cutover locks (`.restore_cutover_*.lock*`), state files (`.restore_cutover_*.state`), or temporary restore staging files (`tmp_restore_*`, `.staging_*`) in `BACKUP_DIR` are rejected.

4. **Canonical Path Resolution:**
   - Symlinks, `..` relative segments, trailing slashes, and paths with nonexistent targets whose ancestors exist are canonicalized using Ruby `Pathname#realpath` / fallback canonicalization.
   - Symlinks pointing into the storage tree, or symlinks within the storage tree pointing outside, are detected and rejected.
   - Ambiguous or unresolvable canonical paths fail closed.

5. **File Type Enforcement:**
   - Archives must be regular files (`[ -f ]`). Directories, missing files, FIFOs (named pipes), Unix sockets, and block/character devices (e.g. `/dev/null`) are rejected immediately.

6. **Pre-Flight Execution Timing:**
   - Validation occurs before any mutual exclusion lock is acquired, before any database connection is opened, and before any temporary files or directories are created. Rejection produces zero side effects.

7. **Actionable Errors Without Secret Exposure:**
   - Errors identify the rejected path and reason (e.g. `❌ CRITICAL SAFETY ERROR: Database encrypted archive path '/rails/storage/...' overlaps TARGET_STORAGE_DIR '/rails/storage'!`) without exposing encryption keys, fingerprints, or decrypted payloads.

8. **Operator Remediation:**
   - Always place manually transferred or custom archives in the designated backup vault (`/rails/backups` or `/tmp/custom_vault`), never inside the Active Storage directory.

---

## 4. Cold-Start Restoration Runbook

### Scenario: Total Loss of Primary Production Host

```mermaid
flowchart TD
    A[Disaster Event: Primary Host Destroyed] --> B[Provision Fresh Server with Docker]
    B --> C[Clone Carty Repository onto Host]
    C --> D[Pull .env & Keys from Secrets Vault]
    D --> E[Start PostgreSQL Service: docker compose up -d db]
    E --> F[Configure AWS S3 Restore IAM Credentials]
    F --> G[Run Remote Restore: db_backup_restore.sh restore_remote latest]
    G --> H[Gate 1: Decrypt Manifest & Verify Key Fingerprint]
    H --> I[Gate 2: Verify Encrypted Archive Checksums]
    I --> J[Gate 3: Decrypt DB & Verify Plaintext SHA-256]
    J --> K[Restore Schema & Data via pg_restore]
    K --> L[Gate 4: Decrypt Storage & Extract Blobs]
    L --> M[Start App Services: docker compose up -d]
    M --> N[Run Post-Restore Verification Smoke Test]
```

### Step 1: Provision Clean Server
Install Docker Engine and Docker Compose on a fresh Ubuntu LTS host. Clone the repository:
```bash
git clone -b main git@github.com:your-agency/carty.git /opt/carty
cd /opt/carty
```

### Step 2: Restore Environment Variables & Keys
Retrieve the client's `.env` configuration from your team's secrets manager. Ensure the following variables are present:
```env
BACKUP_ENCRYPTION_KEY=<vaulted-backup-key>
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=<vaulted-primary-key>
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=<vaulted-deterministic-key>
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=<vaulted-salt>
DATABASE_URL=postgresql://postgres:<db-password>@db:5432/ecommerce_production
POSTGRES_PASSWORD=<db-password>
BACKUP_OFFSITE_DESTINATION=s3://carty-backups-client-store/production/
AWS_REGION=us-east-1
AWS_ACCESS_KEY_ID=<restore-scoped-access-key>
AWS_SECRET_ACCESS_KEY=<restore-scoped-secret-key>
```

### Step 3: Launch PostgreSQL Service
```bash
docker compose -f docker-compose.prod.yml up -d db
```
Wait 5 seconds for PostgreSQL to report healthy:
```bash
docker compose -f docker-compose.prod.yml exec -T db pg_isready -U postgres
```

### Step 4: Execute Safe Remote Restoration
Run the automated remote restoration workflow:
```bash
docker compose -f docker-compose.prod.yml run --rm \
  -e TARGET_DB=ecommerce_production \
  -e TARGET_STORAGE_DIR=/rails/storage \
  -e ALLOW_PRODUCTION_OVERWRITE=yes \
  -e CONFIRM_DESTRUCTIVE_RESTORE=yes \
  backend /rails/script/db_backup_restore.sh restore_remote latest
```

#### What this automated command does:
1. **Concurrency Control (Local Mutual Exclusion):**
   Acquires an exclusive cutover lock for `TARGET_DB` before inspecting state files or modifying resources.
   - Uses kernel-managed advisory locking (`flock` on file descriptor 200) in Linux container environments.
   - Falls back to atomic directory lock (`.lock_d`) with PID liveness inspection on platforms without `flock`.
   - Prevents concurrent restores or race conditions between restore and rollback workers.
2. **Discovery & Download:** Queries S3 for the newest `carty_manifest_<timestamp>.json.enc` and downloads matching ciphertext archives.
3. **Pre-Restore Cryptographic Gates & Backup-Age Policy:**
   - Decrypts manifest, verifies key fingerprint, and verifies SHA-256 digests of ciphertext database and storage archives.
   - **Age-Based Operational Warning vs. Hard Expiration Gate:**
     - *Soft Operational Warning:* Backups older than 72 hours emit an operational warning notice during restore to alert operators of stale data recovery.
     - *Hard Expiration Gate (`MAX_BACKUP_AGE_HOURS`):* When `MAX_BACKUP_AGE_HOURS` is set (e.g. `MAX_BACKUP_AGE_HOURS=24`), Carty enforces a strict fail-closed gate. The restore will abort immediately if the manifest timestamp is missing, unparseable, in the future (>300 seconds clock skew), or older than the configured threshold.
     - *Intentional Override:* Operators can bypass the expiration gate for forensic disaster recovery by setting `ALLOW_STALE_RESTORE=yes`.
     - *Replay Protection Scope & Limitation:* Backup age gates reject expired or forward-dated archives. However, **age checks do not constitute comprehensive replay protection**. An attacker possessing a previously valid, unmodified backup generated within the allowable age window could replay it unless external transaction sequence or state tracking is enforced.
4. **Decryption & Plaintext Verification:** Decrypts archives into temporary files and validates plaintext checksums against manifest before touching staging databases.
5. **Staging Population:** Restores database into isolated staging database `${TARGET_DB}_staging_$$` via `pg_restore`. For Active Storage, detects whether `${TARGET_STORAGE_DIR}` is a mountpoint: if so, extracts into `${TARGET_STORAGE_DIR}/.staging_$$` (ensuring atomic moves on the same filesystem); otherwise, extracts into `${TARGET_STORAGE_DIR}_staging_$$` (skipped in database-only mode).
6. **Post-Restore Deep Integrity Verification Gates (100% Mandatory Gate):**
   - **Table Count Gate:** Ensures restored database contains tables and matches or exceeds manifest table count.
   - **Schema Migration Gate:** Compares newest schema migration version in `schema_migrations` against manifest.
   - **Referential Integrity Gate:** Checks for orphaned `active_storage_attachments` referencing missing `active_storage_blobs`.
   - **Exhaustive Active Storage Disk Verification:** 100% of referenced blob records in `active_storage_blobs` are verified against staging disk via bounded-memory streaming (skipped in database-only mode).
     - **Exact Byte-Size Verification:** Compares referenced byte size with actual disk file size. Fails closed on nonzero truncated files and unexpected size expansions.
     - **Path Escape & Symlink Defense:** Rejects symlinks (preventing host escapes), verifies POSIX read permissions, verifies key syntax, and strictly rejects path traversal keys (`../`).
7. **Crash-Consistent Persistence Protocol & Two-Phase Cutover Promotion:**
   > [!IMPORTANT]
   > **Cross-System Atomicity Reality:** PostgreSQL catalog renames (`ALTER DATABASE ... RENAME`) and POSIX directory renames (`rename(2)`) cannot share a distributed ACID transaction. Therefore, Carty uses an explicit, crash-consistent state machine with pre-cutover quarantine and deterministic recovery.
   - **Crash-Consistent State File Protocol:**
     - State files record versioned metadata (`VERSION=1.0`, `STATE`, `TARGET_DB`, `TARGET_STORAGE`, `STAGING_DB`, `STAGING_STORAGE`, `ROLLBACK_DB`, `ROLLBACK_STORAGE`, `TARGET_DB_EXISTS`, `TARGET_STORAGE_EXISTS`, `TARGET_STORAGE_IS_MOUNTPOINT`, `TIMESTAMP`, `PID`).
     - State transitions are written to an isolated temporary file (`.state.tmp.$$.$RANDOM`), permissions restricted to `chmod 0600`, flushed via `sync -d` and parent directory sync, and promoted atomically via `mv -f`. Readers never observe partially written or corrupted state.
   - **Database-Only Restore Semantics:** When restoring without an Active Storage archive, the state file records `TARGET_STORAGE=NONE` and `TARGET_STORAGE_EXISTS=0`. Storage staging, cutover, and verification are cleanly bypassed, allowing standalone database restoration and rollback without affecting existing storage directories.
   - **Phase 1 (Quarantine):** Terminates active connections to `TARGET_DB`, and renames existing `TARGET_DB` to `\"${TARGET_DB}_prerestore_$$\"`. For storage, if `TARGET_STORAGE_DIR` is a mountpoint (e.g. `/rails/storage`), moves existing contents into `.prerestore_$$` without renaming the mountpoint directory itself (avoiding `EBUSY`); if an ordinary directory, moves the directory to `${TARGET_STORAGE_DIR}_prerestore_$$`.
   - **Phase 2 (DB Promotion):** Renames validated staging database `\"${TARGET_DB}_staging_$$\"` to `\"${TARGET_DB}\"`.
   - **Phase 3 (Storage Promotion):** Moves validated staging storage files into `TARGET_STORAGE_DIR` (if storage is included).
   - **Phase 4 (Commit & Purge):** Once both resources are confirmed, state marks `CUTOVER_COMMITTED`, drops quarantine database, safely purges the verified quarantine storage directory (never deleting unverified paths or backup archives), and deletes the cutover state file before releasing the concurrency lock.
   - **Unavailability Interval:** Live traffic observes disruption only during atomic catalog and directory renames (~50ms total).
8. **Deterministic Failure Rollback & Crash Recovery:**
   - **Automatic Trap Rollback:** If storage promotion fails or a process signal (`SIGINT`, `SIGTERM`) arrives after DB promotion, the signal trap immediately catches it, safely demotes `TARGET_DB` back to staging, reinstates the quarantined database and storage, and releases the concurrency lock.
   - **Recovery After Interruption at Each Persisted Phase:**
     - **Before Quarantine / INIT:** Staging failure occurred before any live state was touched. Staging database and files are dropped; live database and storage remain untouched.
     - **Phase QUARANTINED:** Interrupted after live target database was renamed to `${TARGET_DB}_prerestore_$$`. `rollback-cutover` restores the quarantine database (and storage if quarantined) back to `${TARGET_DB}`.
     - **Phase PROMOTING_DB (Crash Window Reconciliation):** Interrupted while `STATE=PROMOTING_DB` was recorded, either before or immediately after PostgreSQL executed `ALTER DATABASE <staging_db> RENAME TO <target_db>`, but before `STATE=DB_PROMOTED` was persisted:
       - *Catalog Reconciliation:* Does not assume target existence implies successful promotion. Queries PostgreSQL catalog OIDs (`SELECT oid FROM pg_database WHERE datname=...`) and matches against recorded `STAGING_DB_OID` and `ROLLBACK_DB_OID`.
       - *Crash after rename:* If `TARGET_DB` holds `STAGING_DB_OID`, rollback demotes `TARGET_DB` back to `STAGING_DB`, then reinstates `ROLLBACK_DB` (`${TARGET_DB}_prerestore_$$`) back to `TARGET_DB`.
       - *Crash before rename:* If `STAGING_DB` still holds `STAGING_DB_OID`, rollback drops or preserves staging and reinstates `ROLLBACK_DB` to `TARGET_DB`.
       - *Retry / idempotent recovery:* If `TARGET_DB` already holds `ROLLBACK_DB_OID`, rollback completes cleanup without double-reversing.
       - *Storage consistency guard:* Storage reinstatement is strictly gated on database reconciliation success. Quarantine storage is never reinstated if database promotion reversal fails.
     - **Phase DB_PROMOTED:** Interrupted after new database was promoted to `${TARGET_DB}`, but before storage promotion. `rollback-cutover` demotes `${TARGET_DB}` back to staging using OID validation, and reinstates `${TARGET_DB}_prerestore_$$`.
     - **Phase PROMOTING_STORAGE / STORAGE_PROMOTED:** Interrupted during storage cutover. `rollback-cutover` demotes the new database and storage, and restores both quarantine database and quarantine storage.
     - **Phase CUTOVER_COMMITTED:** Cutover was completed and validated. State file is terminal; quarantine resources have been cleaned.
   - **Operator Procedures for Contradictory Database Identity or Catalog State:**
     - *Fail-Closed Invariant:* If `TARGET_DB` contains an unrecognized/alien OID (neither `STAGING_DB_OID` nor `ROLLBACK_DB_OID`), or if both target and rollback databases are missing, rollback halts immediately with an explicit error and nonzero exit code. It will never drop, rename over, or destroy an unrecognized database.
     - *Diagnostics:* Run `status-cutover <target_db>` to compare recorded state against live catalog OIDs:
       ```bash
       docker compose -f docker-compose.prod.yml run --rm backend \
         /rails/script/db_backup_restore.sh status-cutover ecommerce_production
       ```
     - *Query Live Catalog Directly:*
       ```bash
       docker compose -f docker-compose.prod.yml exec -T db psql -U postgres -d postgres \
         -c "SELECT oid, datname FROM pg_database WHERE datname LIKE '%ecommerce_production%';"
       ```
     - *Artifact Preservation During Manual Recovery:* Do NOT delete or overwrite any recovery artifacts:
       1. Cutover state file: `/rails/tmp/restore_cutover_${TARGET_DB}_*.state` (contains original PID, database names, storage paths, and OIDs).
       2. Quarantined database: `${TARGET_DB}_prerestore_$$`.
       3. Staging database: `${TARGET_DB}_staging_$$`.
       4. Quarantined storage: `${TARGET_STORAGE_DIR}_prerestore_$$` or `${TARGET_STORAGE_DIR}/.prerestore_$$`.
       5. Concurrency lock file: `/tmp/db_restore_cutover_${TARGET_DB}.lock`.
     - *Generation Consistency Verification Before Declaring Recovery Complete:*
       1. Confirm target database OID matches the intended generation (`ROLLBACK_DB_OID` for rollback, or `STAGING_DB_OID` for cutover).
       2. Check table record counts and latest timestamps (`SELECT max(created_at) FROM active_storage_blobs;`).
       3. Ensure storage files in `TARGET_STORAGE_DIR` match blob keys in the target database so no storage/database generation split-brain exists.
       4. Run readiness health check (`docker compose -f docker-compose.prod.yml exec -T backend curl -f "http://localhost:3000/api/v1/health?probe=readiness"`).
   - **Status Inspection (`status-cutover` / `--status`):** Non-mutating mode to inspect recorded state and reconcile against actual database/filesystem reality:
     ```bash
     docker compose -f docker-compose.prod.yml run --rm backend \
       /rails/script/db_backup_restore.sh status-cutover ecommerce_production
     ```
   - **Explicit Target Rollback (`rollback-cutover`):** To prevent accidental data loss across unrelated databases, rollback requires an explicit target database name or state file path:
     ```bash
     docker compose -f docker-compose.prod.yml run --rm backend \
       /rails/script/db_backup_restore.sh rollback-cutover ecommerce_production
     ```
   - **Mass Rollback Safety Gate:** Running `rollback-cutover` with no arguments will refuse to execute if state files exist. Mass rollback requires deliberate confirmation:
     ```bash
     docker compose -f docker-compose.prod.yml run --rm backend \
       /rails/script/db_backup_restore.sh rollback-cutover --all --force
     ```
   - **Defense in Depth Parsing:** The rollback handler treats recovery state files as untrusted inputs. Database names are strictly validated (`^[a-zA-Z0-9_]+$`), PostgreSQL system databases (`postgres`, `template0`, `template1`) are rejected, SQL identifiers are double-quoted, and storage paths are verified against system root directories (`/`, `/etc`, `..`). Corrupted or malformed state files fail closed and are preserved for manual investigation.

### Step 5: Start Application Services
```bash
docker compose -f docker-compose.prod.yml up -d
```

### Step 6: Post-Restoration Verification & Health Check
Run the internal health and smoke check:
```bash
# 1. Verify health endpoint (the API's port is not published, so ask from inside the container)
docker compose -f docker-compose.prod.yml exec -T backend curl -f "http://localhost:3000/api/v1/health?probe=readiness"

# 2. Check table records in database
docker compose -f docker-compose.prod.yml exec -T db psql -U postgres -d ecommerce_production \
  -c "SELECT count(*) FROM products; SELECT count(*) FROM orders; SELECT count(*) FROM active_storage_blobs;"

# 3. Verify Active Storage file presence on disk
docker compose -f docker-compose.prod.yml exec -T backend ls -la /rails/storage/
```

---

## 5. Security & Least-Privilege IAM Architecture

### 5.1 Credential Role Separation
To protect against backup deletion by ransomware or compromised host credentials, **separate backup creation credentials from restoration credentials**:

| Credential Role | Used By | Required Permissions | Explicitly Denied |
| :--- | :--- | :--- | :--- |
| **Backup Uploader** | Production Application Host (Cron) | `s3:PutObject`, `s3:AbortMultipartUpload`, `s3:ListBucketMultipartUploads` | `s3:DeleteObject*`, `s3:GetObject`, `s3:PutBucketPolicy` |
| **Restore Reader** | Disaster Recovery / Cold-Start Host | `s3:GetObject`, `s3:ListBucket` | `s3:PutObject`, `s3:DeleteObject*` |
| **Backup Administrator** | SecOps / Terraform (Cloud Console) | Lifecycle rules, Object Lock configuration | Day-to-day application host access |

### 5.2 Backup Host IAM Policy (Least-Privilege Upload Only)
Applied to `carty-backup-uploader` IAM identity used by the production backup cron:
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowBackupUploadsOnly",
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:AbortMultipartUpload"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store/*"
    },
    {
      "Sid": "AllowMultipartUploadInspection",
      "Effect": "Allow",
      "Action": [
        "s3:ListBucketMultipartUploads"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store"
    },
    {
      "Sid": "ExplicitDenyDeletesAndDownloads",
      "Effect": "Deny",
      "Action": [
        "s3:DeleteObject",
        "s3:DeleteObjectVersion",
        "s3:GetObject"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store/*"
    },
    {
      "Sid": "ExplicitDenyObjectListing",
      "Effect": "Deny",
      "Action": [
        "s3:ListBucket"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store"
    }
  ]
}
```

### 5.3 Restore Host IAM Policy (Least-Privilege Read Only)
Applied to `carty-backup-reader` IAM identity vaulted for disaster recovery cold-starts:
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowBackupDownloadsOnly",
      "Effect": "Allow",
      "Action": [
        "s3:GetObject"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store/*"
    },
    {
      "Sid": "AllowManifestAndObjectDiscovery",
      "Effect": "Allow",
      "Action": [
        "s3:ListBucket"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store"
    },
    {
      "Sid": "ExplicitDenyMutationsAndDeletes",
      "Effect": "Deny",
      "Action": [
        "s3:PutObject",
        "s3:DeleteObject",
        "s3:DeleteObjectVersion",
        "s3:AbortMultipartUpload"
      ],
      "Resource": "arn:aws:s3:::carty-backups-client-store/*"
    }
  ]
}
```

### 5.4 Command to IAM Role Mapping Matrix

| Script Command | Invoked Action | Required S3 API Operations | Required IAM Role |
| :--- | :--- | :--- | :--- |
| `db_backup_restore.sh backup` | Daily automated snapshot and replication | `PutObject`, `AbortMultipartUpload`, `ListBucketMultipartUploads` | `carty-backup-uploader` |
| `s3_storage_provider.rb cleanup-multiparts` | Prune abandoned multipart parts | `ListBucketMultipartUploads`, `AbortMultipartUpload` | `carty-backup-uploader` |
| `s3_storage_provider.rb check uploader` | Pre-flight uploader health test | `ListBucketMultipartUploads` | `carty-backup-uploader` |
| `s3_storage_provider.rb check reader` | Pre-flight reader health test | `ListBucket` (`list_objects_v2`) | `carty-backup-reader` |
| `s3_storage_provider.rb latest-timestamp` | Discover newest manifest timestamp | `ListBucket` (`list_objects_v2`) | `carty-backup-reader` |
| `s3_storage_provider.rb download <key> <dest>` | Retrieve individual encrypted artifact | `GetObject` | `carty-backup-reader` |
| `s3_storage_provider.rb download-set <ts> <dest>` | Retrieve timestamped artifact trio | `ListBucket`, `GetObject` | `carty-backup-reader` |
| `db_backup_restore.sh restore_remote <ts>` | Complete automated remote restore | `ListBucket`, `GetObject` | `carty-backup-reader` |
| `db_backup_restore.sh status-cutover [target_db]` | Non-mutating inspection of recorded state vs actual resources | None (Local Postgres & filesystem only) | Local operator / root |
| `db_backup_restore.sh rollback-cutover <target_db>` | Revert partial cutover promotion to pre-restore state | None (Local Postgres & filesystem only) | Local operator / root |

### 5.5 Object Lock & Retention Policy Evaluation
- **Versioning:** Must be enabled on the backup bucket so overwrites create versions rather than destroying data.
- **Unique Keys vs. Versioning:** Because Carty generates timestamped filenames (`carty_backup_YYYYMMDD_HHMMSS.sql.gz.enc`), each daily backup creates a new *current* object rather than a noncurrent version. S3 Versioning acts as an immutable safety net: if an attacker or misconfigured script attempts to overwrite or delete a backup, S3 creates a delete marker or noncurrent version.
- **Noncurrent Version Expiration:** Configure lifecycle rules to expire noncurrent versions after 7 days, preventing accidental storage accumulation if duplicate uploads occur.
- **Object Lock (Governance Mode vs. Compliance Mode):**
  - **Governance Mode (Recommended):** Objects cannot be deleted or overwritten by standard credentials during the retention period, but an authorized administrator with `s3:BypassGovernanceRetention` can override retention if emergency deletion is required.
  - **Compliance Mode (Strict Warning):**
    > [!WARNING]
    > **NEVER enable Compliance Mode without explicit written authorization.**
    > Compliance Mode is **legally irreversible**—not even the AWS root account can delete objects or delete the bucket before the retention period expires. Enabling compliance mode prematurely can incur unexpected and irreversible AWS cloud storage costs.

---

## 6. Notification Webhook & Failure Observability

Configure `BACKUP_NOTIFICATION_WEBHOOK` in `.env` to receive structured incident notifications (Slack, Discord, PagerDuty, or custom monitoring):

### 6.1 Configuration Options
- `BACKUP_NOTIFICATION_WEBHOOK`: Full HTTPS webhook URL.
- `BACKUP_NOTIFICATION_REQUIRED`: Set to `true` to force backup runs to fail closed if notification delivery cannot be completed.

### 6.2 Success Notification Event
```json
{
  "app": "carty",
  "environment": "production",
  "store_slug": "client-brand",
  "timestamp": "2026-10-25T02:00:15Z",
  "event": "carty.backup.success",
  "status": "success",
  "message": "Carty backup 20261025_020000 completed and replicated offsite",
  "details": {
    "timestamp": "20261025_020000",
    "database": "carty_backup_20261025_020000.sql.gz.enc",
    "storage": "carty_storage_20261025_020000.tar.gz.enc",
    "manifest": "carty_manifest_20261025_020000.json.enc",
    "mode": "online"
  }
}
```

### 6.3 Failure Notification Event
```json
{
  "app": "carty",
  "environment": "production",
  "store_slug": "client-brand",
  "timestamp": "2026-10-25T02:00:15Z",
  "event": "carty.backup.failure",
  "status": "failure",
  "message": "Offsite replication failed for snapshot 20261025_020000",
  "details": {
    "timestamp": "20261025_020000",
    "stage": "staging_or_transport",
    "error_code": 1
  }
}
```
*Secret Redaction:* All webhook payloads pass through recursive sanitization that scrubs AWS keys, passwords, bearer tokens, and hex secrets before network transmission.

---

## 7. Cloud Storage Cost & Lifecycle Engineering

### 7.1 Engineering Assumptions & Workload Sizing
Calculations are based on standard AWS US-East-1 public list pricing and explicitly stated assumptions:

1. **Workload Profiles:**
   - **Baseline Store (Launch / Low Volume):** 500 MB compressed PostgreSQL dump + 2.0 GB Active Storage tarball = **2.5 GB / backup set**.
   - **Active Store (Mid-Tier Volume):** 5.0 GB compressed PostgreSQL dump + 20.0 GB Active Storage tarball = **25.0 GB / backup set**.
2. **Backup Cadence:** Exactly 1 backup set per day (3 object uploads per day: DB archive, storage archive, manifest).
3. **Retention Policies:**
   - **Tier A (Standard DR):** 30 days retention. Retained entirely in S3 Standard.
   - **Tier B (Extended Compliance):** 90 days retention. Days 1–30 in S3 Standard, Days 31–90 transitioned to S3 Standard-IA.

### 7.2 Storage-Class Analysis & The Glacier 90-Day Early Deletion Trap
> [!CAUTION]
> **Glacier Flexible Retrieval is a financial penalty trap for a 30-day retention window.**
> Amazon S3 Glacier Flexible Retrieval and S3 Glacier Instant Retrieval enforce a **strict 90-day minimum storage duration commitment**.
> If an object is transitioned to Glacier Flexible Retrieval and expired or deleted at 30 days, AWS bills for the remaining **60 days of pro-rated storage as an early deletion fee**.
> Furthermore, Glacier Flexible Retrieval requires **1 to 5 hours of asynchronous job initiation** before bytes can be read, completely breaching the < 30-minute RTO target.
>
> **Minimum Storage Duration Commitments by Class:**
> - **S3 Standard:** 0 days minimum duration. No early deletion fees. Instant retrieval. No data retrieval fees. **Optimal for ≤ 30-day retention.**
> - **S3 Standard-IA:** 30 days minimum duration. Transitioning on Day 30 satisfies the minimum duration commitment. $0.01/GB data retrieval fee upon restore.
> - **S3 Glacier Flexible Retrieval:** 90 days minimum duration. Unsuitable for 30-day retention; only appropriate for archival storage kept > 90 days.

### 7.3 Two Deployment Contexts

#### Context A: Independent Development (₹0 Out-of-Pocket Budget)
- **Expenditure:** Exactly **₹0 / $0.00**.
- **Architecture:** Zero cloud resources provisioned. No AWS account creation or payment methods configured.
- **Verification Strategy:** Local testing using SDK client stubs (`stub_responses: true`), Open3 subprocess isolation, and local Docker PostgreSQL containers.
- **Cloud Independence:** Backup and restoration scripts operate identically against local mock directories without touching external networks or incurring AWS API fees.

#### Context B: Client-Funded Production (Client-Owned AWS Account)
- **Account Governance:** Provisioned exclusively inside a **client-owned AWS account**. The client retains root ownership, credit card billing, and administrative sovereignty.
- **Normal Monthly Costs (30-Day Retention in S3 Standard):**
  - **Baseline Store (2.5 GB/day, 75 GB cumulative stored):** $1.73 / month storage + $0.00045 API requests = **~$1.73 / month**.
  - **Active Mid-Tier Store (25 GB/day, 750 GB cumulative stored):** $17.25 / month storage + $0.00045 API requests = **~$17.25 / month**.
- **Extended Compliance (90-Day Retention, Days 31–90 in Standard-IA):**
  - **Baseline Store (225 GB cumulative stored: 75 GB Std + 150 GB IA):** $1.73 (Std) + $1.88 (IA) = **~$3.61 / month**.
  - **Active Store (2,250 GB cumulative stored: 750 GB Std + 1,500 GB IA):** $17.25 (Std) + $18.75 (IA) = **~$36.00 / month**.
- **Disaster Recovery Drill Costs (25 GB Active Store):**
  - *In-Region Restoration (EC2 to S3 in same region):* $0.00 data transfer out.
  - *External / Internet Egress Restoration:* 25 GB * $0.09/GB = **$2.25 per drill**.

### 7.4 Cost Escalation Drivers & Safety Safeguards
1. **Orphaned Multipart Uploads:** Network interruptions during large archive uploads leave uncompleted parts that consume storage indefinitely.
   - *Safeguard:* S3 Lifecycle rule `AbortIncompleteMultipartUpload` set to **7 days** automatically deletes lingering parts. Script command `s3_storage_provider.rb cleanup-multiparts` enables manual inspection.
2. **Lifecycle Deletion of Only Surviving Copies:**
   - *Risk:* A naive rolling 30-day expiration rule deletes backups when they turn 30 days old. If the backup cron has silently failed for 30 consecutive days, the lifecycle rule will delete the last remaining valid backup!
   - *Safeguard:* Enable `BACKUP_NOTIFICATION_REQUIRED=true` and pair with an external dead-man's-snitch / staleness monitor (e.g. Healthchecks.io, Better Uptime) that alerts operators within 24 hours of a missing backup.
3. **AWS Free Tier & Promotional Credit Uncertainties:**
   - AWS Free Tier includes 5 GB of S3 Standard storage for the first 12 months. For a 25 GB active store, 745 GB exceeds the free tier and is billed immediately.
   - Promotional credits expire and do not cover all AWS services (e.g. Route 53 domain registrations). When credits expire or exhaust, AWS automatically charges the credit card on file without warning.
4. **AWS Budgets & Spending Control Limits:**
   - AWS Budgets and CloudWatch billing alerts are **informational alerts only**.
   - They send email/SNS notifications when estimated spending crosses thresholds, but they do **NOT** act as a hard circuit breaker or automatically terminate resources to prevent billing.
   - Operators must configure AWS Budgets with zero-spend / threshold alerts to monitor unexpected costs proactively.

---

## 8. Phase C — Real Cloud Onboarding Checklist

Follow this checklist when provisioning real Amazon S3 offsite storage. **Stop before incurring cloud charges without client authorization.**

- [ ] **1. Account Verification & Ownership:**
  - Confirm the target AWS account is owned and billed by the client (or authorized client entity).
  - Verify AWS Budget alerts are configured with email thresholds.
- [ ] **2. S3 Bucket Provisioning:**
  - Create a private S3 bucket (e.g. `carty-backups-<client-store>`) in the target AWS region (e.g. `us-east-1`).
  - Enable all 4 "Block Public Access" controls (ACLs and bucket policies).
- [ ] **3. Encryption & Protection:**
  - Enable default Server-Side Encryption (SSE-S3).
  - Enable Bucket Versioning.
  - Optionally enable Object Lock in Governance Mode (do NOT enable Compliance Mode).
- [ ] **4. S3 Lifecycle Rules:**
  - Rule 1: Transition current objects to S3 Standard-IA at **30 days** (only if keeping backups > 30 days). Expire current objects at **90 days** (or approved retention duration). Do NOT transition to Glacier if expiring at ≤ 30 days.
  - Rule 2: Expire noncurrent versions after **7 days**.
  - Rule 3: Abort incomplete multipart uploads after **7 days**.
- [ ] **5. IAM Provisioning (Role Separation):**
  - Create IAM policy `CartyBackupUploaderPolicy` (Section 5.2) and attach to user `carty-backup-uploader`.
  - Create IAM policy `CartyBackupReaderPolicy` (Section 5.3) and attach to user `carty-backup-reader`.
- [ ] **6. Credential Placement:**
  - Deploy `carty-backup-uploader` credentials to production host `.env` or AWS EC2 IAM Instance Profile.
  - Vault `carty-backup-reader` credentials and `BACKUP_ENCRYPTION_KEY` in the organization password manager.
- [ ] **7. Connectivity Verification:**
  - Verify uploader permissions:
    `docker compose exec backend ruby /rails/script/s3_storage_provider.rb check uploader`
  - Verify reader permissions:
    `docker compose exec backend ruby /rails/script/s3_storage_provider.rb check reader`
- [ ] **8. Non-Production Execution Drill:**
  - Trigger backup: `docker compose exec backend /rails/script/db_backup_restore.sh backup`
  - Verify webhook notification delivered.
  - Execute test restoration into disposable database `ecommerce_drill_verify`:
    `docker compose exec -e TARGET_DB=ecommerce_drill_verify -e CONFIRM_DESTRUCTIVE_RESTORE=yes backend /rails/script/db_backup_restore.sh restore_remote latest`
- [ ] **9. Phase C Sign-off:** Sign off on Disaster Recovery Operational Status.

### 8.1 Post-Drill Verification: Confirming Backups Remain Intact
Whenever executing a recovery drill or restoration verification test, verify that all local and remote backup archives remain untouched:
1. **List Backup Archives in Vault:**
   ```bash
   docker compose exec backend ls -la /rails/backups/
   ```
2. **Confirm Artifact Trio Integrity:**
   Ensure that the `.sql.gz.enc`, `.tar.gz.enc`, and `.json.enc` files from earlier backup runs are still present with unmodified timestamps and file sizes.
3. **Run the Non-Destructive Pipeline Check:**
   ```bash
   docker compose exec -T backend /rails/script/db_backup_restore.sh verify
   ```
   *Pass Condition:* The check works in its own temporary directory (`/tmp/carty_verify_*`) and a disposable database, so it never touches `/rails/backups`. Run `ls -la /rails/backups/` again afterwards: file names, sizes and timestamps must match step 2, confirming that quarantine cleanup, staging promotion, and rollback left every backup vault file alone. A restore always checks the manifest's ciphertext and plaintext SHA-256 digests before it changes anything.

---

## 9. Environment Variables & Operational Configuration Reference

The following table documents all environment variables used by the backup, encryption, verification, and recovery scripts along with their actual runtime defaults:

| Variable | Scope | Required / Optional | Real Runtime Default | Operational Description |
| :--- | :--- | :--- | :--- | :--- |
| `BACKUP_ENCRYPTION_KEY` | Backup & Restore | Required in Production | None (Generates `/tmp/.carty_dev_backup_key` in dev/test) | Master 256-bit symmetric key (64 hex characters) used for AES-256-GCM encryption of database dumps, storage archives, and manifests. |
| `BACKUP_ENCRYPTION_KEY_FILE` | Backup & Restore | Optional | `/tmp/.carty_dev_backup_key` | Alternative path to file containing `BACKUP_ENCRYPTION_KEY`. |
| `DATABASE_URL` | Backup & Restore | Optional | `""` | Standard PostgreSQL connection URI. Automatically parsed for host, port, user, password, and database name. |
| `DB_NAME` | Backup & Restore | Optional | Explicit `DB_NAME`, else URI database, else `POSTGRES_DB`, else `ecommerce_production` (prod) / `ecommerce_development` (dev) | Logical database name to backup or target. Explicit `DB_NAME` takes precedence over ambient `POSTGRES_DB`. |
| `DB_HOST` | Backup & Restore | Optional | URI host, else ambient `DB_HOST`, else `db` | Database server hostname or IP. |
| `DB_PORT` | Backup & Restore | Optional | URI port, else ambient `DB_PORT`, else `5432` | Database server port. |
| `DB_USER` | Backup & Restore | Optional | URI user, else `POSTGRES_USER`, else `DATABASE_USER` (as set in the production `.env`), else `postgres` | Database superuser/owner name. |
| `DB_PASSWORD` | Backup & Restore | Optional | URI password, else `POSTGRES_PASSWORD`, else `DATABASE_PASSWORD` (as set in the production `.env`), else `password` | Database user password. Exported as `PGPASSWORD`. |
| `STORAGE_DIR` | Backup & Restore | Optional | `/rails/storage` if present, else `${SCRIPT_DIR}/../storage` | Path to live Active Storage root containing attachment blobs. |
| `BACKUP_DIR` | Backup & Restore | Optional | `/rails/backups` if container, else `${SCRIPT_DIR}/../backups` | Destination directory for encrypted backup archives and cutover state files. Strictly isolated from `STORAGE_DIR`. Mode is hardened to `chmod 700`. |
| `RETENTION_DAYS` | Backup | Optional | `7` | Retention window for local archives. Prunes sets older than N days, while guaranteeing preservation of the newest valid backup set. |
| `BACKUP_MODE` | Backup | Optional | `online` | Snapshot consistency mode: `online` (hardlink freezing under `REPEATABLE READ`) or `quiesced` (paused ingress). |
| `BACKUP_OFFSITE_DESTINATION` | Backup Transport | Optional | `""` | Offsite S3 bucket URI (e.g. `s3://carty-backups-client-store/production/`). If empty and no offsite command is provided, offsite sync is skipped. |
| `BACKUP_OFFSITE_COMMAND` | Backup Transport | Optional | `""` | Custom command for replicating backup archives (e.g. `rsync`, custom script, or `true` in test fixtures). |
| `BACKUP_OFFSITE_REQUIRED` | Backup Transport | Optional | `false` | If `true`, a backup fails closed when neither `BACKUP_OFFSITE_DESTINATION` nor `BACKUP_OFFSITE_COMMAND` is configured, instead of silently keeping archives on the host only. Set it once offsite storage exists. |
| `AWS_S3_BUCKET` | Backup Transport | Optional | `""` | Bucket name; setting it (as an alternative to an `s3://` `BACKUP_OFFSITE_DESTINATION`) selects the S3 provider. Credentials come from `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and, for non-AWS providers (R2, MinIO), `AWS_S3_ENDPOINT`. |
| `STORE_SLUG` | Backup | Optional | `carty` | Recorded in the encrypted manifest so an archive can be matched to its store. |
| `BACKUP_NOTIFICATION_WEBHOOK` | Observability | Optional | `""` | Webhook URL for structured success and failure incident notifications. |
| `BACKUP_NOTIFICATION_REQUIRED` | Observability | Optional | `false` | If set to `true`, failure to deliver notification webhook causes backup to fail closed. |
| `TARGET_DB` | Restore | Required for restore | None | Explicit target database name for restoration cutover. System databases (`postgres`, `template0`, `template1`) are rejected. |
| `TARGET_STORAGE_DIR` | Restore | Optional | `${STORAGE_DIR}` | Target Active Storage disk directory. If omitting storage archive, operates in database-only mode (`TARGET_STORAGE=NONE`). |
| `CONFIRM_DESTRUCTIVE_RESTORE` | Restore | Required for existing DB | None | Safety safeguard. Must be explicitly set to `yes` to allow overwriting an existing target database or storage directory. |
| `ALLOW_PRODUCTION_OVERWRITE` | Restore | Required if `TARGET_DB` is production | None | High-security gate. Must be explicitly set to `yes` if `TARGET_DB=ecommerce_production`. |
| `MAX_BACKUP_AGE_HOURS` | Restore | Optional | None (Soft notice if > 72h) | If set (e.g. `24`), fails closed if backup manifest timestamp is missing, unparseable, future-dated, or older than N hours. |
| `ALLOW_STALE_RESTORE` | Restore | Optional | None | Must be set to `yes` to override the `MAX_BACKUP_AGE_HOURS` gate during historical recovery. |
| `ALLOW_UNVERIFIED_RESTORE` | Restore | Optional | None | Must be set to `yes` to bypass manifest signature/digest checks when restoring unmanifested legacy or standalone archives. |
| `TEST_RESTORE_DB` | Verification Drill | Optional | `ecommerce_restore_verify` | Disposable database used during non-destructive verification drills. |


