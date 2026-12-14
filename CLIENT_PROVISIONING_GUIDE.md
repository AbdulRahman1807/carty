# 🚀 Carty — Client Provisioning & Deployment Guide

This guide details the repeatable, production-ready workflow for onboarding, deploying, and maintaining independent, client-customized ecommerce instances using Carty.

---

## 1. Architectural Model

- **Single Store per Deployment:** Each client deployment runs its own application instance, connected to its own isolated PostgreSQL database, Active Storage volume, Razorpay credentials, and custom domain.
- **Unified Reusable Codebase:** A single core codebase powers all deployments. Routine branding, layout styling, payment keys, catalog products, and business policies are configuration-driven. Core bug fixes and feature enhancements are applied to the shared repository and pulled by each client deployment.
- **Zero Shared Runtime State:** No client instance shares database records, customer identities, payment webhooks, or encryption keys with another client.
- **Services in Each Deployment:** `db` (PostgreSQL), `backend` (Rails API), `worker` (Solid Queue: emails, refunds, image versions and the scheduled jobs in `config/recurring.yml`), `typesense` (product search; not exposed publicly), `storefront` (Node.js 24 server that renders the shop's pages for search engines and fast first loads; not exposed publicly) and `frontend` (nginx: TLS, security headers, static assets, image caching, and the reverse proxy to `storefront` and `backend`).

---

## 2. Onboarding Workflow (Step-by-Step)

### Step 1: Obtain Approved Application Release
Check out the approved release tag of Carty on the client's deployment host (never `main`, which holds unreleased work):
```bash
git clone git@github.com:your-agency/carty.git client-store-app
cd client-store-app
git checkout vX.Y.Z
```

### Step 2: Configure Environment Variables & Secrets
Create the deployment's `.env` configuration file. Generate fresh, independent cryptographic secrets for this instance:

```bash
# Generate secrets (64-hex chars / 32-byte keys)
SECRET_KEY_BASE=$(openssl rand -hex 64)
JWT_SECRET_KEY=$(openssl rand -hex 32)
BACKUP_ENCRYPTION_KEY=$(openssl rand -hex 32)
```

> **Key preservation:**
> - **Never lose or overwrite `BACKUP_ENCRYPTION_KEY`:** without it, encrypted backups can't be restored. Store it in your team's password manager or secrets vault alongside the client's database credentials.
> - **Instance Isolation:** Always generate unique keys for each client deployment; never share keys across multiple client stores.

Populate the `.env` file:
```env
# Application Environment
RAILS_ENV=production
STORE_NAME="Client Brand Name"
STORE_SLUG="client-brand"
APP_HOST="store.clientdomain.com"
FRONTEND_URL="https://store.clientdomain.com"
ALLOWED_ORIGINS="https://store.clientdomain.com,https://www.clientdomain.com"

# Secrets
SECRET_KEY_BASE=<generated-secret-key-base>
JWT_SECRET_KEY=<generated-jwt-secret-key>
BACKUP_ENCRYPTION_KEY=<generated-backup-key>
# Product search server (Typesense, runs in the stack). Any long random string: openssl rand -hex 32
TYPESENSE_API_KEY=<generated-typesense-key>

# Dedicated Database (the db container creates ecommerce_production for this user)
DATABASE_USER=client_user
DATABASE_PASSWORD=<generated-database-password>

# Payment Gateway (Razorpay)
RAZORPAY_KEY_ID=rzp_live_xxxxxxxxxxxxxx
RAZORPAY_KEY_SECRET=yyyyyyyyyyyyyyyyyyyyyyyy
RAZORPAY_WEBHOOK_SECRET=zzzzzzzzzzzzzzzzzzzz

# Outbound Email: required. The API will not boot in production without Resend or SMTP.
RESEND_API_KEY=re_xxxxxxxxxxxxxx
# or any SMTP provider: SMTP_ADDRESS, SMTP_PORT (587), SMTP_USERNAME, SMTP_PASSWORD
# Required with either: an address on a domain verified with that provider.
MAILER_SENDER="Client Brand <orders@clientdomain.com>"

# Error reporting (optional; blank = off). Two projects in sentry.io or a self-hosted GlitchTip:
# a Ruby/Rails one for the API and job worker, a JavaScript one for the storefront and browsers.
SENTRY_DSN=https://<public-key>@o0.ingest.sentry.io/<rails-project-id>
STOREFRONT_SENTRY_DSN=https://<public-key>@o0.ingest.sentry.io/<javascript-project-id>

# Optional AI Shopping Assistant / RAG Services (defaults to false)
AI_ENABLED=false
# When AI_ENABLED=true, the answer model needs credentials:
# LLM_PROVIDER=openai
# LLM_API_KEY=sk-live-xxxxxxxxxxxxxx
# Product search embeddings run inside the app (EMBEDDING_PROVIDER=local, the default) with the
# open-source multilingual-e5-small model: no key and no per-request cost. The model (~470 MB)
# downloads from Hugging Face on first use into the embedding_models_prod volume. After the first
# deploy, embed the catalogue once:
#   docker compose -f docker-compose.prod.yml exec backend bin/rails ai:embeddings:backfill ALL=true
```

`docker-compose.prod.yml` loads the whole `.env` into the `backend` and `worker` containers, so every setting the app reads works from there: the `STORE_NAME` above, the `RATE_LIMIT_*` throttles, `ACTIVE_STORAGE_BUCKET` and the `AWS_*` keys, `BACKUP_NOTIFICATION_WEBHOOK`. `backend-api/.env.example` documents them all. The `storefront` and `frontend` containers get only what the compose file gives them.

### Step 3: Launch Containers & Initialize Database
Build the images, create the database tables in a one-off container, then start the stack (migrating first means the API and the job worker never start on an empty database):
```bash
docker compose -f docker-compose.prod.yml build
docker compose -f docker-compose.prod.yml run --rm backend bin/rails db:migrate
docker compose -f docker-compose.prod.yml up -d
```

`FRONTEND_URL` must be the store's public `https://` address: canonical URLs, share previews, `/sitemap.xml` and `/robots.txt` are built from it.

Build the product search index (typo-tolerant search). Until it exists, search falls back to the database:
```bash
docker compose -f docker-compose.prod.yml exec backend bin/rails search:reindex
```

Initialize the client store record:
```bash
docker compose -f docker-compose.prod.yml exec backend bin/rails store:setup
```

The store starts as a **draft**: visitors see a "coming soon" page with the store's name and logo (HTTP 503, not indexed), while the team can sign in, set everything up and preview the store as it will look. It opens only when the owner publishes it (Step 9).

### Step 4: Bootstrap the Store Owner
Securely create the verified store owner account without insecure defaults or frontend exposure:
```bash
docker compose -f docker-compose.prod.yml exec -e ADMIN_EMAIL="admin@clientdomain.com" \
  -e ADMIN_PASSWORD="SuperSecureAdminPassword123!" \
  -e ADMIN_NAME="Jane Doe" backend bin/rails store:bootstrap_admin
```

The store team has two roles:

- **Owner**: everything, including Settings (store details, legal and tax, shipping, payments, publishing), the team, the activity log, refunds issued by hand and resolving payment reviews.
- **Staff**: products, categories, product fields, collections, the Online store (homepage, banners, announcement bar, About and FAQ), orders, shipping, cancellations, returns and reviews (moderation and replies). Cancellations and received returns refund the customer automatically; staff can't refund more than the returned items' value.

The owner invites people from **Admin › Settings › Team**; each invitee sets their own password from the emailed link (valid for 7 days). The store always keeps at least one owner. Sensitive changes are recorded in **Admin › Settings › Activity** with who made them and the old and new values.

### Step 5: Store Identity, Theme & Settings
**Theme (you, in the repo).** Colours, fonts and visual layout (grid columns, banner style) are maintained by the developer, not the client. What the homepage shows is the client's: they arrange it in **Admin › Online store** (banners, announcement bar, homepage sections, About and FAQ pages) and group products in **Admin › Collections**. Each client has a theme file in `backend-api/config/themes/<client>.json` (copy `carty.json` as a starting point), committed to the repo and applied to the store with:

```bash
bin/rails "store:apply_theme[acme]"      # applies config/themes/acme.json
bin/rails "store:export_theme[acme]"     # writes the store's current theme to that file
```

A theme file may contain only `theme`, `colors`, `typography` and `layout`; invalid colours or fonts are rejected without changing the store. The admin API refuses theme changes.

**Settings (the client, in the admin).** **Admin › Settings** has tabs for:
- **Store details:** name, tagline, description, shopper wording (return reasons, review question, chat box hint), public contact details, the switch for review-request emails, and uploads for the logo (shown in the store header) and favicon (browser tab and phone home-screen icon; a square 512 × 512 PNG works best). The support email set here is used in every customer email (and is where customer replies go). **Order notification emails** (up to 5) receive the staff emails: new paid orders, payments that need review, duplicate payments and return requests. If left empty, they go to the support email.
- **Legal & tax:** legal entity, GSTIN, grievance officer, GST state (shown read-only when the GSTIN decides it), default GST rate, and invoice and credit-note prefixes (locked once that financial year's series has started).
- **Shipping & returns:** flat rate, free-shipping threshold, return window, the "usually delivered in…" texts for standard and remote areas, and the PIN codes (or 3 to 5 digit prefixes) you don't deliver to. Product pages estimate delivery from these.
- **Payments:** cash on delivery (off by default; an optional largest order total sent cash on delivery) and the read-only Razorpay status (see Step 7). With cash on delivery on, checkout offers it for deliveries in India with a phone number; the order is confirmed when placed, its GST invoice is issued when it ships, and it is marked paid when the team marks it delivered. A parcel the courier brings back is recorded with **Returned by courier** on the order (cancelled, restocked, invoice reversed by a credit note). Returns of cash-paid orders are refunded by the team (UPI, bank transfer or cash), who record how and the reference.
- **Couriers:** shipping an order offers Delhivery, Blue Dart, Xpressbees, Ekart, DTDC, India Post and Shadowfax (`backend-api/config/couriers.yml`); the customer's tracking link is made from the tracking number (DTDC, India Post and Shadowfax link to their tracking page). Any other courier can be typed in with its own link.
- **Store status:** publish or return to draft, plus the launch checklist.

### Step 6: Catalog Setup & Media Upload
1. Log in to the Admin Dashboard at `https://store.clientdomain.com/login` with the bootstrapped administrator credentials.
2. Navigate to **Categories** to organize the client's product taxonomy, and to **Product fields** to set up what its products can have (size, material and so on).
3. Add products, configure variant SKUs, set prices, and upload high-resolution images (JPEG, PNG, WebP or GIF, up to 5 MB).
4. Active Storage attaches images directly to the client's independent storage volume. Each upload is turned upright, stripped of metadata (EXIF, GPS location) and capped at 2400 pixels. A background job then makes AVIF and WebP versions at several widths, plus a JPEG/PNG fallback, and the storefront serves them with `<picture>`. Versions are served from `/rails/active_storage/representations/proxy/...` with a far-future `Cache-Control`, so a CDN or proxy in front of the app can cache them indefinitely.
5. Upgrading a store that already has images: run `bin/rails store:generate_image_versions` once after deploying, so existing images get their versions in the background instead of on first view.

### Step 7: Payment & Webhook Configuration
1. In the Razorpay Merchant Dashboard:
   - Generate API keys in Test mode (for pre-launch testing) or Live mode (for production).
   - Configure the Webhook URL: `https://store.clientdomain.com/api/v1/payments/webhook`, with a webhook secret you generate.
   - Subscribe to events: `payment.authorized`, `payment.captured`, `payment.failed`, `order.paid`, `refund.processed`, `refund.failed`.
   - The client should own the Razorpay account (their KYC, their payouts) and send you the keys through a secure channel (a password-manager share or one-time secret link, not chat or email).
2. Set `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET` and `RAZORPAY_WEBHOOK_SECRET` in the deployment's environment and restart the backend. Credentials are deployment configuration only: they cannot be entered or viewed in the admin panel, so a compromised admin login cannot redirect payments.
3. Check **Admin › Settings › Payments**: it should show *Connected*, the expected mode (Test or Live), the last 4 characters of the key ID, and *Webhook secret: Set*. After a test payment, *Last webhook processed* should update.
4. Optional: `bin/rails razorpay:smoke` exercises the gateway against Razorpay test mode (it refuses live keys).

### Emails the store sends
All are sent once per event, in the store's own name, by a background job after the change is saved (failed sends are retried every 5 minutes). Preview them in development at `/rails/mailers`, or read what a running development stack sent in Mailpit (`http://localhost:8025`). The review-request and back-in-stock emails come from the `worker`'s scheduled jobs, so the `worker` must be running.

| To | When |
|---|---|
| Customer | Order confirmed (paid, or cash on delivery with the amount to keep ready); payment link for an order the team created; payment failed; payment under review; order shipped (courier and tracking); delivered (with the return deadline); a week later, a request to review what they bought (can be switched off in Settings › Store details); cancelled (confirmed orders only, with any refund; also when the courier brings it back); return requested, approved (with the return address), rejected, received; refund processed; a sold-out size they asked about is back in stock |
| Staff | New order (paid, or cash on delivery); payment needs review; duplicate payment; return requested |

### Step 8: Pre-Launch Smoke Testing
First run the launch checklist. It fails (non-zero exit) on anything that blocks real orders or compliance: legal details, GST registration (including the demo GSTIN), the support email, Razorpay keys and webhook secret, and products in stock. The same checklist is on the admin dashboard.

```bash
bin/rails store:launch_check
```

Then verify the critical paths:
1. **Health Check:** `curl -f https://store.clientdomain.com/api/v1/health` (returns 200 OK).
2. **Storefront Config:** `curl -s https://store.clientdomain.com/api/v1/storefront/config` answers 403 with only the store's branding while it is a draft, and 200 with the full settings once published.
3. **Cart & Test Checkout:** Place a test order using Razorpay Test Mode card numbers. If the store offers cash on delivery, place one that way too, then mark it shipped and delivered and check it shows as paid.
4. **Webhook Processing:** Verify that simulated webhook calls transition the order to `confirmed` and `paid`.
5. **Customer Registration & Verification:** Verify that customer signups deliver verification emails.
6. **Server-Rendered Pages:** while the store is a draft, `curl -s https://store.clientdomain.com/ | grep -o '<title>[^<]*'` shows "Coming soon | <store name>"; signed in, the team sees the real pages under a preview notice. After publishing, the title is the store's own, and a product page's source contains its name, price and a `<link rel="canonical">`. `docker compose -f docker-compose.prod.yml ps storefront` reports `healthy`.
7. **Search Engine Files:** `curl https://store.clientdomain.com/robots.txt` shows `Disallow: /` while the store is a draft, then the private paths and the `Sitemap:` line once it is published; `/sitemap.xml` lists the products after publishing.

### Step 9: Domain, SSL, & Launch
1. Point the client's DNS `A` or `CNAME` record to the deployment host IP.
2. Verify that the stack started in Step 3 is running (Nginx automatically starts in ACME HTTP-01 bootstrap mode on port 80 when certificate files do not exist yet).
3. Obtain Let's Encrypt SSL certificates using webroot verification:
   ```bash
   certbot certonly --webroot -w /var/www/certbot -d store.clientdomain.com
   ```
   *(If deploying on an apex domain with `ENABLE_WWW_ALIAS=true`, include both domain SANs: `-d clientdomain.com -d www.clientdomain.com`)*.
4. Reload Nginx to activate production HTTPS mode:
   ```bash
   docker compose -f docker-compose.prod.yml exec frontend nginx-reload
   ```
   *(Alternatively: `docker compose -f docker-compose.prod.yml exec frontend nginx -s reload` or `docker compose -f docker-compose.prod.yml restart frontend`).*
5. In Admin › Settings › Store status, publish the storefront (it needs the legal details and a verified owner email). The "coming soon" page is replaced by the store, which is now live!
6. Add the domain to Google Search Console (and Bing Webmaster Tools, if wanted) and submit `https://store.clientdomain.com/sitemap.xml`. Product slugs are permanent, so links shared from now on keep working.

#### Behind a tunnel or load balancer (no certificate on the server)

When something in front of the server ends TLS (a Cloudflare Tunnel, a load balancer), set in `.env` instead of obtaining a certificate:

```bash
TLS_MODE=proxy
APP_HOST="store.clientdomain.com"   # the public hostname the tunnel serves
EDGE_BIND_ADDRESS=127.0.0.1         # only the proxy on this host can reach nginx
REAL_IP_HEADER=CF-Connecting-IP     # Cloudflare; the default, X-Forwarded-For, suits most others
```

nginx then serves the store over plain HTTP on port 80, and the proxy is pointed at it (`http://localhost:80`). The visitor's address is taken from `REAL_IP_HEADER`, and only on connections from `TRUSTED_PROXY_CIDRS` (default: the private networks). Rate limits depend on it, so never publish port 80 to the internet in this mode, and after going live confirm that the backend log shows visitors' own addresses, not the proxy's.

---

## 3. Maintenance, Backups, & Upgrades

### Automated Certificate Renewal
Certbot checks certificates twice daily. Configure automated renewal with an Nginx reload deploy hook via host cron or systemd timer:
```bash
0 3 * * * certbot renew --quiet --deploy-hook "docker compose -f /path/to/docker-compose.prod.yml exec -T frontend nginx-reload"
```

### Automated Paired Backups & Offsite Transport (OPS-05)

Schedule daily encrypted backups via cron:
```bash
0 2 * * * docker compose -f /path/to/docker-compose.prod.yml exec -T backend /rails/script/db_backup_restore.sh backup >> /var/log/carty_backup.log 2>&1
```

The backend runs as user `rails`. A backup volume created by an image older than the release that fixed its ownership is owned by root, and every backup fails with "Operation not permitted". Fix it once, as root:
```bash
docker compose -f docker-compose.prod.yml run --rm -u root backend sh -c 'chown rails:rails /rails/backups && chmod 700 /rails/backups'
```

Rotate the backup log, which cron only appends to, in `/etc/logrotate.d/carty-backup`:
```
/var/log/carty_backup.log {
    weekly
    rotate 8
    compress
    missingok
    notifempty
}
```
Container logs are rotated by Docker itself: every service in `docker-compose.prod.yml` keeps at most 5 files of 10 MB.

- **Backup Consistency Architecture & Guarantees (OPS-05):**
  Merely assigning identical timestamp strings to independent files does not guarantee consistency. Carty coordinates database and Active Storage backups using a defensible snapshotting and quiescence strategy:
  1. **PostgreSQL ACID Snapshot Lifetime Management:** A dedicated background `psql` session opens a `REPEATABLE READ` transaction and executes `pg_export_snapshot()`. PostgreSQL creates a server-side transaction snapshot that remains valid **only while the exporting session is active**. `pg_dump` imports this snapshot via `--snapshot=<id>`. Once `pg_dump` finishes dumping, the exporter commits and terminates. If the exporting session aborts or commits prematurely, PostgreSQL invalidates the snapshot and `pg_dump` strictly fails with `invalid snapshot identifier`.
  2. **Active Storage Disk Service & Online Backup Guarantees:**
     - In Rails Active Storage with `DiskService`, completed blobs are assigned unique 28-character secure tokens and are never modified in place (updates create new blobs with new keys; deletions unlink directory entries).
     - **What Online Hardlinking Guarantees:** An instantaneous hardlink snapshot (`cp -al`) is taken while the database snapshot is exported. It is staged inside the storage volume itself (`/rails/storage/.carty_backup_snapshot_*`, removed when the backup ends), because a hardlink can't cross into the separate backups volume. If an entry can't be hardlinked, the backup copies it instead and logs a warning. For all completed uploads whose metadata is recorded in the database snapshot, the hardlinked file is immutable and consistent. If an existing image is deleted or replaced in live storage (via `File.delete`) while the backup runs, the hardlink preserves the data blocks because POSIX unlinking only decrements the link count.
     - **In-Flight Upload Risks (Online Limitation):** Hardlinks share disk inodes with live files. If an upload is actively streaming data blocks to disk during `cp -al`, subsequent in-flight writes modify the data blocks shared by the hardlink. Furthermore, database table locks do not freeze filesystem I/O in Puma threads or background workers.
     - **Recursive-Copy Fallback is Non-Atomic:** If hardlinks cannot be created (e.g. across different mount boundaries), the script falls back to recursive copy (`cp -r`). **`cp -r` is non-atomic and does not provide point-in-time consistency**: files are copied sequentially, meaning files copied later in the directory tree reflect a later point in time than files copied earlier.
  3. **Strict-Consistency Quiesced Backup Procedure (Supported by Existing Setup):**
     There is no `MAINTENANCE_MODE` environment variable implemented in the application. To achieve mathematically strict, mutually consistent backups with zero in-flight writes or uploads (e.g., prior to major version upgrades, database migrations, or financial audits), use the following procedure supported by the existing Docker Compose setup:
     - **Step A (Stop Ingress Traffic First):** Stop the Nginx ingress container:
       ```bash
       docker compose -f docker-compose.prod.yml stop frontend
       ```
       *Effect:* Closes external ports 80 and 443, preventing any new HTTP requests, uploads, or API traffic from reaching the backend.
     - **Step B (Drain In-Flight Requests & Background Jobs):** Stop the backend application container with an explicit grace period:
       ```bash
       docker compose -f docker-compose.prod.yml stop -t 30 worker backend
       ```
       *Shutdown sequence:*
       1. **Worker (Solid Queue):** Docker sends `SIGTERM` to `bin/jobs`. The supervisor stops claiming jobs and waits up to `SolidQueue.shutdown_timeout` (5 seconds by default) for running jobs to finish. Jobs still running after that are stopped and recorded as failed, to be retried.
       2. **Backend (Puma):** Docker sends `SIGTERM` to Puma. Puma stops accepting connections and finishes the requests in progress.
       3. **Timeout:** both services set `stop_grace_period: 30s`, matched by `stop -t 30`. A process still running after 30 seconds is killed (`SIGKILL`, exit code 137).
     - **Step C (Verify Clean Quiescent Exit Before Backup):** Check the container exit status:
       ```bash
       docker compose -f docker-compose.prod.yml ps -a worker backend
       ```
       - **What `Exited (0)` Proves vs. What It Does NOT Prove:**
         - `Exited (0)` proves that the container was not forcibly killed by Docker's 30-second timeout (`SIGKILL`).
         - However, `Exited (0)` **does NOT alone guarantee that all background jobs finished cleanly**: Solid Queue's supervisor stops jobs that run past its 5-second shutdown timeout and still exits with code 0.
         - *Verification Precondition:* To claim strict consistency, verify both that `worker` and `backend` report `Exited (0)` and that `docker compose -f docker-compose.prod.yml logs worker` contains no `shutdown_timeout_exceeded` or worker abort messages.
       - **Active Storage Upload Failures & Filesystem/Database Divergence:**
         - PostgreSQL transaction rollback protects uncommitted database records, **not filesystem writes**.
         - If an upload is in flight during shutdown or forced termination:
           - *Direct Uploads:* The database record (`active_storage_blobs`) is created and committed *prior* to file streaming. If the client upload is cut off, a committed database record exists pointing to a missing or incomplete file on disk.
           - *Controller Uploads:* Files are written to storage while database metadata is inserted. If the container is terminated forcibly (`SIGKILL`), PostgreSQL rolls back the uncommitted metadata, but binary fragments already flushed to disk remain on the filesystem as unreferenced orphaned files.
         - **Under forced termination (`SIGKILL` / exit 137), database and filesystem consistency CANNOT be promised.**
       - **Conservative Operational Rule: If Not Clean, Do Not Claim Strict Consistency:**
         - If the container exited with code 137 (killed by Docker) or if logs indicate background job timeouts, **do not proceed under a strict-consistency claim**.
         - The safest supported recovery procedure is:
           1. Immediately restart the stack: `docker compose -f docker-compose.prod.yml up -d`.
           2. Allow Solid Queue to recover stalled executions and allow clients to retry failed requests.
           3. Address the long-running workload (e.g. increase worker timeouts or drain queues during low-traffic windows).
           4. Retry the maintenance quiescence procedure when traffic is low.
     - **Step D (Execute Quiesced Backup):** If and only if shutdown verified cleanly, run the paired backup via a one-off container while `db` remains active:
       ```bash
       docker compose -f docker-compose.prod.yml run --rm backend /rails/script/db_backup_restore.sh backup
       ```
       *Effect:* Backs up the fully quiescent database and storage directory with zero concurrent write processes.
     - **Step E (Resume Application Services):**
       ```bash
       docker compose -f docker-compose.prod.yml up -d
       ```
       *Effect:* Restarts `backend`, `worker`, `storefront` and `frontend`, returning the storefront to service.
     - **Step F (Recovery Steps if Backup Fails While Stopped):**
       If the backup command fails partway through (e.g., storage I/O error or offsite transfer failure):
       1. The automatic exit trap in `db_backup_restore.sh` immediately deletes all temporary `.staging_*` files and terminates exporter sessions.
       2. **Do not leave production services down.** Immediately restore customer service:
          ```bash
          docker compose -f docker-compose.prod.yml up -d
          ```
       3. Inspect the failure logs (`/var/log/carty_backup.log` or container stdout) to diagnose the underlying error before re-attempting the maintenance procedure.
  4. **Atomic Promotion & Failure Traps:** Archives are generated in temporary staging files (`.staging_*`). If either `pg_dump`, storage archiving, AEAD encryption, or offsite replication fails, an exit trap deletes all staging fragments and terminates the exporter session. Partial archives are never published or marked complete.
- **Offsite Transport & Disaster Recovery Architecture (OPS-05):**
  - **Status:** `IMPLEMENTED & VERIFIED LOCALLY (Phase A & B Passed; Phase C Real Provider Drill Pending Client Authorization)`. No backup has been replicated to a real cloud bucket yet; set `BACKUP_OFFSITE_REQUIRED=true` once one exists.
  - **Implemented Components:**
    1. **AWS S3 Provider (`script/s3_storage_provider.rb`):** Built with official `aws-sdk-s3` gem. Provides streaming upload/download, automatic multipart chunking (>15MB) with chunk retry, interrupted multipart cleanup (`cleanup_multiparts`), and custom endpoints (MinIO, Cloudflare R2, LocalStack).
    2. **Cryptographic Manifest (`script/backup_manifest.rb`):** Generates `carty_manifest_<timestamp>.json.enc` recording AES-256-GCM key fingerprints, ciphertext SHA-256, and plaintext SHA-256 for all artifacts. Validates that database, storage, and manifest belongs to the exact same point-in-time, strictly rejecting swapped, mutated, or truncated archives before touching databases.
    3. **Incident Notifications (`script/backup_notifier.rb`):** Structured webhook alerts via `BACKUP_NOTIFICATION_WEBHOOK` on backup success or failure, with recursive secret redaction and fail-closed options (`BACKUP_NOTIFICATION_REQUIRED=true`).
    4. **Remote Retrieval & Restore:** Commands `download <timestamp|latest>` and `restore_remote <timestamp|latest>` for one-step remote recovery.
  - **Comprehensive Runbook:** See [DISASTER_RECOVERY_RUNBOOK.md](DISASTER_RECOVERY_RUNBOOK.md) for full cold-start restore instructions, least-privilege IAM policies, RPO/RTO metrics, and cloud onboarding checklists.
  - **Configuration Parameters:**
    - `BACKUP_OFFSITE_DESTINATION`: S3 bucket URI (e.g. `s3://carty-backups-client-store/production/`) or mounted directory.
    - `BACKUP_NOTIFICATION_WEBHOOK`: HTTPS endpoint for operational alerts.
    - `BACKUP_NOTIFICATION_REQUIRED=true`: Strictly enforces fail-closed behavior if webhook alerts cannot be delivered.
    - `BACKUP_OFFSITE_REQUIRED=true`: Strictly enforces fail-closed behavior if offsite replication fails.
- **Cryptographic Key Independence:**
  - **NEVER store encryption keys in backup archives or upload them to offsite backup destinations.**
  - The `BACKUP_ENCRYPTION_KEY` must be vaulted independently in a secure credential manager (e.g. 1Password, Bitwarden Secrets Manager, AWS Secrets Manager, or HashiCorp Vault).
  - Without the exact matching `BACKUP_ENCRYPTION_KEY`, encrypted archives cannot be decrypted.

### Disaster Recovery: Full Host Loss Restore Procedure (Safe by Default)

The restore script is **fail-safe by default**:
- It requires an explicit `TARGET_DB` and refuses to default to the live database.
- It validates database names against SQL injection (`^[a-zA-Z0-9_]+$`) and blocks system catalogs (`postgres`, `template0`, `template1`).
- It verifies the actual PostgreSQL connection identity and credentials before executing any SQL statements.
- It requires `ALLOW_PRODUCTION_OVERWRITE=yes` if `TARGET_DB` matches the live configured database.
- It requires `CONFIRM_DESTRUCTIVE_RESTORE=yes` if `TARGET_DB` or non-empty target storage already exists.
- It strictly validates the cryptographic manifest (`.json.enc`), refusing restore if artifacts are mismatched, swapped, or truncated (unless `ALLOW_UNVERIFIED_RESTORE=yes` is explicitly provided for legacy backups).
- **Isolated Staging Restoration, Exhaustive Integrity Gates, & Crash-Consistent Mountpoint Cutover:** Restores into an isolated staging database (`<target>_staging_<pid>`) and staging storage directory under an exclusive local mutual-exclusion concurrency lock (kernel `flock` or atomic `.lock_d`). Deeply validates table counts, schema migrations, Active Storage referential integrity (zero orphaned attachments), and **exhaustive Active Storage disk blob integrity** (100% disk lookup across nested and flat layouts, exact byte-size verification failing on nonzero truncation or size expansion, symlink rejection, POSIX read permissions, and traversal prevention; no sampling, bounded streaming memory). Replay defense enforces `MAX_BACKUP_AGE_HOURS` unless overridden by `ALLOW_STALE_RESTORE=yes`. Only after all gates pass does the crash-consistent cutover sequence execute: existing targets are quarantined (`<target>_prerestore_<pid>`), staging resources are promoted, and quarantine is purged only after commit. For Docker production environments, backup archives reside on a dedicated named volume (`rails_backups_prod` at `/rails/backups`) completely isolated from the Active Storage volume (`rails_storage_prod` at `/rails/storage`). When restoring to the `/rails/storage` mountpoint, cutover uses mountpoint-internal staging (`.staging_<pid>`) and quarantine (`.prerestore_<pid>`) on the same physical filesystem, avoiding `EBUSY` mountpoint rename errors and guaranteeing that backup archives are never moved or deleted. State transitions follow an atomic write-and-rename persistence protocol with `0600` permissions and directory synchronization. If any failure or signal interruption occurs during staging or promotion, the system automatically rolls back to the pre-restore state without data loss or split-brain mismatch. If an uncatchable catastrophic crash occurs, operators can inspect recorded state non-destructively via `status-cutover` and execute explicit target recovery via `rollback-cutover <target_db>`.

In the event of total server loss:
1. **Provision Fresh Host:** Set up a clean server with Docker and clone the Carty repository.
2. **Retrieve Vaulted Secrets:** Pull the original `.env` file containing `BACKUP_ENCRYPTION_KEY` and `DATABASE_PASSWORD` from your secure secrets vault.
3. **Start PostgreSQL Container:**
   ```bash
   docker compose -f docker-compose.prod.yml up -d db
   ```
4. **Execute Automated Remote Restore:**
   ```bash
   docker compose -f docker-compose.prod.yml run --rm \
     -e TARGET_DB=ecommerce_production \
     -e TARGET_STORAGE_DIR=/rails/storage \
     -e ALLOW_PRODUCTION_OVERWRITE=yes \
     -e CONFIRM_DESTRUCTIVE_RESTORE=yes \
     backend /rails/script/db_backup_restore.sh restore_remote latest
   ```
5. **Start Application Stack:**
   ```bash
   docker compose -f docker-compose.prod.yml up -d
   ```
6. **Rebuild Search and Certificates:** neither is in the backup. Run `docker compose -f docker-compose.prod.yml exec backend bin/rails search:reindex`, then issue TLS certificates (Step 9).
7. **Verify Storefront:** Confirm that product catalog images and customer orders load without missing-file errors, and that **Admin › Settings › Payments** shows *Connected*.

### Routine Restore Verification (Non-Destructive)

Verify the integrity of the backup and recovery pipeline without modifying production data:
```bash
docker compose -f docker-compose.prod.yml exec -T backend /rails/script/db_backup_restore.sh verify
```
This automated suite tests paired backup creation, AES-256-GCM encryption, cryptographic manifest generation, decryption into a temporary disposable database (`ecommerce_restore_verify`), Active Storage file extraction and SHA-256 checksum verification, tampering rejection, and offsite transport hooks.

### Updating the store
Deploy only release tags. Migrations run before the new code starts, so the API and the job worker never run against an older schema. Note the current tag first (`git describe --tags`): it is what you roll back to.

1. Fetch the release:
   ```bash
   git fetch --tags
   git checkout vX.Y.Z
   ```
2. Back up the database and uploads (see the backup section above):
   ```bash
   docker compose -f docker-compose.prod.yml exec -T backend /rails/script/db_backup_restore.sh backup
   ```
3. Build the new images (the running store is untouched):
   ```bash
   docker compose -f docker-compose.prod.yml build
   ```
4. Run the new release's migrations in a one-off container:
   ```bash
   docker compose -f docker-compose.prod.yml run --rm backend bin/rails db:migrate
   ```
5. Start the new release:
   ```bash
   docker compose -f docker-compose.prod.yml up -d
   ```
6. Check its health:
   ```bash
   curl -f https://store.clientdomain.com/api/v1/health
   ```

**Rolling back:** check out the previous tag, `build`, then `up -d`. If the new release's migrations can't run backwards cleanly, restore the backup from step 2 instead (DISASTER_RECOVERY_RUNBOOK.md). Client-specific configuration and data live in the database and `.env`, so an update never changes them.

### Database Connection Pool Sizing & Capacity Planning (OPS-04)

- **PostgreSQL Connection Capacity:** The production database image (`pgvector/pgvector:pg15`) defaults to `max_connections = 100` with `superuser_reserved_connections = 3`, providing **97 connections** for application clients.
- **Process Model & Concurrency:**
  - **Puma Web Server (`backend` container):** Uses `RAILS_MAX_THREADS` threads (defaults to 5 in production Compose, 3 in development).
    One process by default; `WEB_CONCURRENCY` in `.env` runs more, each with its own threads, memory (about 150-250 MB, about 120 MB more with the local AI embedding model) and connection pool. At most `RAILS_MAX_THREADS` minus 2 shopping-assistant chats run at once in each process (at least 1), so checkout and payment webhooks always have threads; a chat beyond that is answered 503 with `Retry-After`.
  - **Solid Queue (`worker` container):** `bin/jobs` runs the Solid Queue supervisor with 3 worker threads, 1 dispatcher, and its heartbeat.
- **Active Record Pool Resolution:**
  Each process (web and worker) maintains an independent Active Record connection pool configured in `config/database.yml`:
  1. `DB_POOL`: Explicit override. Strictly validated; empty, whitespace-only, non-numeric, zero, or negative values abort startup with an `ArgumentError`.
  2. `RAILS_DB_POOL`: Alternate explicit override, evaluated if `DB_POOL` is unset. Strictly validated with the same rules.
  3. `max(RAILS_MAX_THREADS, 5)`: Default fallback when neither override is set. Provides a baseline floor of 5 connections tailored to the default Solid Queue topology.
- **Environment-Variable Scope in Production:**
  `backend` and `worker` share one set of settings (`x-backend-environment` in `docker-compose.prod.yml`), so a `DB_POOL` override applies to each of them: `DB_POOL=8` gives Puma an 8-connection pool and Solid Queue another 8 (up to 16 connections). To size them separately, override `DB_POOL` in that service's own `environment`.
- **Pool Floor Scope & Background Worker Concurrency:**
  - In `config/queue.yml`, Solid Queue configures 3 worker threads and 1 dispatcher. Active Record connections are checked out dynamically during active query/transaction execution and returned when idle. In peak concurrent bursts (all 3 worker threads actively querying while the dispatcher polls and supervisor writes liveness), up to 4–5 connections may be checked out simultaneously.
  - The pool floor of 5 is a **configuration default tailored to the baseline topology**, NOT a universal guarantee against connection starvation.
  - Any change to background topology—such as increasing `JOB_CONCURRENCY` (spawning multiple worker processes), increasing worker `threads` in `queue.yml`, or adding additional queue dispatchers—increases database connection demand and requires operators to recalculate pool demand and set `DB_POOL` accordingly.
- **Illustrative Theoretical Connection Budget:**
  $$\text{Total Connections} = (\text{Replicas} \times \text{Pool}_{\text{web}}) + (\text{Replicas} \times \text{Pool}_{\text{worker}}) + \text{Operational/Admin Reserve}$$
  - **Single-Container Baseline ($R = 1$):** $(1 \times 5) + (1 \times 5) + 6 = 16 \text{ connections}$ ($81$ connections of headroom remaining, $16.5\%$ of non-superuser capacity utilized).
  - **Illustrative Scaling Calculation:** Under the strict theoretical assumptions of:
    1. Exactly 1 Puma process (`Pool_web = 5`) per `backend` replica and 1 Solid Queue worker process (`Pool_worker = 5`) per `worker` replica;
    2. Zero additional application processes, consoles, or background jobs;
    3. Exactly 6 connections actively utilized for operational tasks (migrations, backups);
    4. Standard default PostgreSQL `max_connections = 100` (97 usable for non-superusers);
    the arithmetic yields: $(R \times 10) + 6 \le 97 \implies R \le 9 \text{ theoretical replicas}$.
  - **Important Operational Reality:** The calculation above is an illustrative theoretical budget under ideal assumptions, **not a tested, guaranteed, or recommended production capacity limit**. Real-world capacity depends directly on actual deployment topology, process counts, configured pool overrides, active database consoles, background task concurrency, and PostgreSQL hardware sizing. For multi-replica deployments or heavy background workloads, operators should deploy an external connection pooler (such as PgBouncer in transaction mode) or tune PostgreSQL `max_connections` and RAM appropriately.

---

## 4. Customization Boundaries

| Feature | Customization Mechanism | Requires Code Change? |
|---------|-------------------------|-----------------------|
| Store Name & Tagline | Admin Dashboard / `.env` | No |
| Brand Colors & Typography | Theme file in `backend-api/config/themes/`, applied with `store:apply_theme` (by the developer) | No |
| Logo, Favicon, Banner | Admin Dashboard / Media Upload | No |
| Homepage, Collections, About & FAQ | Admin › Online store, Collections | No |
| Shipping, Delivery Times, Unserviceable PINs, GST & Return Window | Admin › Settings | No |
| Payment Gateway Keys | `.env` only (the admin shows status, never the keys) | No |
| Cash on Delivery | Admin › Settings › Payments | No |
| Product Catalog & Categories | Admin Dashboard UI or CSV import | No |
| Coupons & Discounts | Admin Dashboard UI (owner only) | No |
| AI Shopping Assistant & RAG | Environment (`AI_ENABLED`, `LLM_API_KEY`) | No |
| Custom 3rd-Party ERP Integration | Isolated Backend Service Extension | Yes |
| Bespoke Interactive 3D Canvas / AR | Custom React Component Module | Yes |
