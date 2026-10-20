# 🚀 Carty — Client Provisioning & Deployment Guide

This guide details the repeatable, production-ready workflow for onboarding, deploying, and maintaining independent, client-customized ecommerce instances using Carty.

---

## 1. Architectural Model

- **Single Store per Deployment:** Each client deployment runs its own application instance, connected to its own isolated PostgreSQL database, Active Storage volume, Razorpay credentials, and custom domain.
- **Unified Reusable Codebase:** A single core codebase powers all deployments. Routine branding, layout styling, payment keys, catalog products, and business policies are configuration-driven. Core bug fixes and feature enhancements are applied to the shared repository and pulled by each client deployment.
- **Zero Shared Runtime State:** No client instance shares database records, customer identities, payment webhooks, or encryption keys with another client.

---

## 2. Onboarding Workflow (Step-by-Step)

### Step 1: Obtain Approved Application Release
Check out the approved release tag or production branch of Carty into the client's deployment host:
```bash
git clone -b main git@github.com:your-agency/carty.git client-store-app
cd client-store-app
```

### Step 2: Configure Environment Variables & Secrets
Create the deployment's `.env` configuration file. Generate fresh, independent cryptographic secrets for this instance:

```bash
# Generate secrets (64-hex chars / 32-byte keys for Rails Active Record Encryption & JWT)
SECRET_KEY_BASE=$(openssl rand -hex 64)
JWT_SECRET_KEY=$(openssl rand -hex 32)
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=$(openssl rand -hex 32)
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=$(openssl rand -hex 32)
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=$(openssl rand -hex 32)
BACKUP_ENCRYPTION_KEY=$(openssl rand -hex 32)
```

> **Critical Security & Key Preservation Requirement:**
> - `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, and `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` are required in production to encrypt merchant payment gateway secrets (`merchant_payment_configs`).
> - The production server enforces strict startup validation: if any of these three variables are missing, the Rails backend will immediately halt with a `KeyError`.
> - **Never lose or overwrite these keys:** If these keys are lost, any encrypted database credentials become permanently unrecoverable, even if database backups are intact. Store these keys securely in your team's password manager or secrets vault alongside the client's database credentials.
> - **Instance Isolation:** Always generate unique keys for each client deployment; never share encryption keys across multiple client stores.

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
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=<generated-primary-key>
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=<generated-deterministic-key>
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=<generated-salt>
BACKUP_ENCRYPTION_KEY=<generated-backup-key>

# Dedicated Database
DATABASE_URL=postgresql://client_user:client_pass@db:5432/client_store_production

# Payment Gateway (Razorpay)
RAZORPAY_KEY_ID=rzp_live_xxxxxxxxxxxxxx
RAZORPAY_KEY_SECRET=yyyyyyyyyyyyyyyyyyyyyyyy
RAZORPAY_WEBHOOK_SECRET=zzzzzzzzzzzzzzzzzzzz

# Outbound Email (Resend or SMTP)
RESEND_API_KEY=re_xxxxxxxxxxxxxx
```

### Step 3: Launch Containers & Initialize Database
Start the dedicated Docker Compose stack:
```bash
docker compose -f docker-compose.prod.yml up --build -d
```

Run database migrations:
```bash
docker compose -f docker-compose.prod.yml exec backend bin/rails db:migrate
```

Initialize the client store record:
```bash
docker compose -f docker-compose.prod.yml exec backend bin/rails store:setup
```

### Step 4: Bootstrap the Initial Store Administrator
Securely create the verified store administrator account without insecure defaults or frontend exposure:
```bash
docker compose -f docker-compose.prod.yml exec -e ADMIN_EMAIL="admin@clientdomain.com" \
  -e ADMIN_PASSWORD="SuperSecureAdminPassword123!" \
  -e ADMIN_NAME="Jane Doe" backend bin/rails store:bootstrap_admin
```

### Step 5: Configure Storefront Identity & Theme Tokens
The administrator can configure storefront branding, layout, and theme tokens via the Admin Dashboard (`/admin/storefront`) or via API (`PATCH /api/v1/admin/storefront/config`):

```json
{
  "storefront_config": {
    "store_name": "Client Brand Name",
    "tagline": "Modern Artisanal Goods",
    "description": "Handcrafted products made with sustainable materials.",
    "theme": "modern",
    "colors": {
      "primary": "#1A365D",
      "secondary": "#2B6CB0",
      "accent": "#D69E2E",
      "neutral": "#1A202C"
    },
    "typography": {
      "font_family": "Inter",
      "heading_font": "Outfit"
    },
    "layout": {
      "product_grid_columns": 4,
      "show_featured_products": true,
      "show_categories": true,
      "show_promotions": true
    },
    "policies": {
      "free_shipping_threshold": 999.00,
      "shipping_flat_rate": 50.00,
      "tax_rate": 0.18,
      "tax_name": "GST (18%)",
      "return_window_days": 14
    }
  }
}
```

### Step 6: Catalog Setup & Media Upload
1. Log in to the Admin Dashboard at `https://store.clientdomain.com/login` with the bootstrapped administrator credentials.
2. Navigate to **Catalog > Categories** to organize the client's product taxonomy.
3. Add products, configure variant SKUs, set prices, and upload high-resolution images.
4. Active Storage attaches images directly to the client's independent storage volume.

### Step 7: Payment & Webhook Configuration
1. In the Razorpay Merchant Dashboard:
   - Generate API keys in Test mode (for pre-launch testing) or Live mode (for production).
   - Configure the Webhook URL: `https://store.clientdomain.com/api/v1/payments/webhook`.
   - Subscribe to events: `payment.captured`, `payment.failed`, `refund.processed`.
2. Configure Razorpay credentials either in `.env` (`RAZORPAY_KEY_ID`, etc.) or through **Admin Dashboard > Settings > Payments**.

### Step 8: Pre-Launch Smoke Testing
Verify all critical paths before opening the storefront to public traffic:
1. **Health Check:** `curl -f https://store.clientdomain.com/api/v1/health` (returns 200 OK).
2. **Storefront Config:** `curl -f https://store.clientdomain.com/api/v1/storefront/config`.
3. **Cart & Test Checkout:** Place a test order using Razorpay Test Mode card numbers.
4. **Webhook Processing:** Verify that simulated webhook calls transition the order to `confirmed` and `paid`.
5. **Customer Registration & Verification:** Verify that customer signups deliver verification emails.

### Step 9: Domain, SSL, & Launch
1. Point the client's DNS `A` or `CNAME` record to the deployment host IP.
2. Obtain Let's Encrypt SSL certificates:
   ```bash
   certbot certonly --webroot -w /var/www/certbot -d store.clientdomain.com
   ```
3. Reload Nginx to serve traffic over HTTPS:
   ```bash
   docker compose -f docker-compose.prod.yml exec nginx nginx -s reload
   ```
4. In the Admin Dashboard, publish the storefront. The store is now live!

---

## 3. Maintenance, Backups, & Upgrades

### Automated Database Backups
Schedule daily encrypted database backups via cron:
```bash
0 2 * * * /path/to/carty/scripts/backup.sh >> /var/log/carty_backup.log 2>&1
```

### Cryptographic Key Preservation & Disaster Recovery
- **Database Backups Are Dependent on Keys:** Rails Active Record Encryption uses envelope encryption with AES-256-GCM. Backups of PostgreSQL tables (`merchant_payment_configs`, etc.) contain encrypted ciphertext. Without the exact matching keys (`ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`), a restored database backup cannot decrypt payment credentials.
- **Key Vaulting:** Store the `.env` file or exported environment secrets in a dedicated encrypted team vault (e.g. 1Password, Bitwarden Secrets Manager, AWS Secrets Manager, or HashiCorp Vault).
- **Key Rotation Protocol:** If keys must be rotated, you must configure a key rotation scheme in Rails using Active Record Encryption key providers before changing the active keys, rather than abruptly replacing the environment variables.

### Applying Core Codebase Updates
When bug fixes or new reusable features are merged into the core Carty repository:

1. Fetch latest changes on the client host:
   ```bash
   git pull origin main
   ```
2. Rebuild containers and run any new migrations:
   ```bash
   docker compose -f docker-compose.prod.yml up --build -d
   docker compose -f docker-compose.prod.yml exec backend bin/rails db:migrate
   ```
3. Verify application health:
   ```bash
   curl -f https://store.clientdomain.com/api/v1/health
   ```
4. Client-specific configuration and data remain completely untouched because all customizations reside in database tables and environment variables.

---

## 4. Customization Boundaries

| Feature | Customization Mechanism | Requires Code Change? |
|---------|-------------------------|-----------------------|
| Store Name & Tagline | Admin Dashboard / `.env` | No |
| Brand Colors & Typography | Design Tokens (`storefront_config`) | No |
| Logo, Favicon, Banner | Admin Dashboard / Media Upload | No |
| Shipping & Tax Rules | `storefront_config.policies` | No |
| Payment Gateway Keys | `.env` or Admin Payments UI | No |
| Product Catalog & Categories | Admin Dashboard UI | No |
| Coupons & Discounts | Admin Dashboard UI | No |
| Custom 3rd-Party ERP Integration | Isolated Backend Service Extension | Yes |
| Bespoke Interactive 3D Canvas / AR | Custom React Component Module | Yes |
