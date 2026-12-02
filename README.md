# 🛒 Carty — Reusable, Client-Customizable Ecommerce Product

Carty is a polished, production-ready, reusable single-store ecommerce platform built with Rails 8, React 18, and PostgreSQL, containerized with Docker.

Designed as an agency-grade foundation, Carty allows you to build, customize, and deploy separate, branded ecommerce stores for multiple clients from a single, maintainable codebase.

---

## 🏛️ Architecture & Business Model

- **One Store per Deployment:** Each client receives an independent deployment with its own database, credentials, domain, and operational boundary. There is no multi-tenant runtime routing, shared customer accounts, or cross-tenant data leak risks.
- **Configuration-Driven Customization:** Brand identity, logos, color palettes, typography, shipping rates, tax rules, and payment keys are managed via database configuration and environment variables without altering core application code.
- **Shared, Reusable Codebase:** A single, clean repository receives bug fixes, performance optimizations, and security updates that can be easily pulled and deployed across all client instances.

---

## 🚀 Tech Stack

- **Backend API**: Ruby on Rails 8.0 (API mode), Puma, Solid Queue, CanCanCan, JWT
- **Frontend Storefront**: React 18, React Router 7 (framework mode, server-side rendering), Vite, TypeScript, Tailwind CSS, TanStack Query
- **Runtime**: Node.js 24 LTS for the storefront server; nginx in front for TLS, static assets and the reverse proxy
- **Database**: PostgreSQL 15
- **Payment Processing**: Razorpay (stateless client supporting store credentials & webhook verification)
- **File Storage**: Active Storage (local disk or S3-compatible cloud storage)
- **Containerization**: Docker & Docker Compose (dev and prod configurations)
- **Testing**: Minitest (models, controllers, integration) & Node.js test runner

---

## 📦 Project Structure

```text
.
├── backend-api/                # Rails 8 REST API backend
│   ├── app/                    # Models, Controllers, Services, Blueprints
│   ├── config/                 # Routes, CORS, database, environments
│   ├── lib/tasks/store.rake    # Store setup & admin bootstrap tasks
│   ├── Dockerfile.dev          # Development Dockerfile
│   ├── Dockerfile.prod         # Multi-stage Production Dockerfile
│   └── test/                   # Backend unit and integration tests
├── web-app/                    # React Router storefront (server-rendered) and admin
│   ├── src/root.tsx            # Document shell, providers, store settings loader
│   ├── src/routes.ts           # Route table: storefront pages, browser-only pages, admin
│   ├── src/routes/             # Route modules: loaders, search metadata, redirects
│   ├── src/                    # Components, Pages, Context, Services
│   ├── Dockerfile.dev          # Development container (react-router dev)
│   └── Dockerfile.prod         # Production images: `storefront` (Node SSR) and `edge` (nginx)
├── docker-compose.yml           # Local development compose stack
├── docker-compose.prod.yml      # Production compose stack
├── nginx.server.conf           # Reverse proxy & SSL termination config
├── CLIENT_PROVISIONING_GUIDE.md# End-to-end client onboarding guide
├── docs/                       # Store owner guide and client handover checklist
└── Makefile                    # Convenient developer shortcuts
```

---

## 🧑‍💻 Local Development Setup

### Prerequisites

- [Docker Desktop](https://www.docker.com/) (running)
- Git

### 1. Start the Development Stack

```bash
docker compose up --build -d
```

### 2. First-Time Database Setup & Admin Bootstrap

Once the containers are running:

```bash
docker compose exec backend bin/rails db:prepare db:seed
```

Bootstrap the store owner (who can then invite the rest of the team from Admin › Settings › Team):

```bash
docker compose exec -e ADMIN_EMAIL="admin@cartyshop.store" \
  -e ADMIN_PASSWORD="AdminPassword123!" \
  -e ADMIN_NAME="Store Owner" \
  backend bin/rails store:bootstrap_admin
```

### 3. Accessing the Application

| Service | URL | Notes |
|---------|-----|-------|
| **Frontend Storefront** | [http://localhost:5173](http://localhost:5173) | Vite HMR enabled |
| **Backend API** | [http://localhost:3000](http://localhost:3000) | Rails API server |
| **API Health Check** | [http://localhost:3000/up](http://localhost:3000/up) | Returns HTTP 200 when alive |
| **Swagger API Docs** | [http://localhost:3000/api-docs](http://localhost:3000/api-docs) | Interactive Swagger UI (dev/test) |
| **PostgreSQL Database** | `localhost:5434` | User: `postgres`, Password: `password` |

---

## 🧪 Running Automated Tests

### Backend Rails Tests
Run the comprehensive test suite (controllers, models, services, integration):
```bash
docker compose exec backend bin/rails test test/controllers test/models test/services test/unit test/integration/single_store_architecture_test.rb
```

### Frontend Tests
Run all storefront and theme token unit tests:
```bash
docker compose exec frontend npm test
```

### Checkout in a Browser (Playwright)
Real storefront and API on a separate, freshly seeded database (`ecommerce_e2e`), with Razorpay replaced by a local fake. Run from the host with the `db` container up; the API starts in a temporary `backend` container. One-time: `npx playwright install chromium`.
```bash
cd web-app && npm run test:e2e
```

### Frontend Production Build & Typecheck
Verify compilation and TypeScript correctness (`build` runs the typecheck first):
```bash
docker compose exec frontend npm run typecheck
docker compose exec frontend npm run build
```

Then check what shoppers download (CI runs this after the build): no storefront page may load admin code, and each stays within a 200 KB (gzip) JavaScript budget.
```bash
docker compose exec frontend npm run check:bundle
```

---

## 🔎 Search Engines & Sharing

Storefront pages are rendered on the server, so search engines and link previews (WhatsApp, Facebook, X) get the full page:

- **Readable URLs**: `/products/linen-shirt`, `/categories/shirts`, `/collections/monsoon`. Slugs come from the name, stay the same when a product is renamed, and old addresses (including `/product/:id`) redirect permanently.
- **Metadata**: title, description, canonical URL, Open Graph and Twitter tags on every page; schema.org JSON-LD for products (price, stock, rating), breadcrumbs, category and collection lists, and the store itself.
- **Sitemap and robots**: `/sitemap.xml` lists every page, category, collection and product (with images); `/robots.txt` keeps crawlers out of cart, checkout, account and admin pages. Both come from the backend.
- **What stays out of search**: cart, checkout, account, sign-in and admin pages render in the browser only and are marked `noindex`, as are search results and multi-category filters. Missing pages answer with a real 404.
- **Draft stores** are not indexed at all: `robots.txt` disallows everything and the sitemap is empty until the store is published.

### Draft and published
A new store starts as a **draft**. The public sees a "coming soon" page with the store's name, logo and colours (HTTP 503 with `Retry-After`); sign-in, password reset, invitations and the admin stay open. The store team, signed in, sees the store as it will look, under a preview notice. The owner publishes it from Admin › Settings › Store status once the legal details are filled in.

---

## 💰 Money

Amounts are exact everywhere; floating-point numbers never carry money.

- **Database and Ruby**: `decimal(12, 2)` columns and `BigDecimal`, rounded half-up to the paisa (`ROUND_HALF_UP`). `PricingService`, `GstCalculator`, `ShippingCalculator` and the coupon checks return `BigDecimal`.
- **API**: every amount is a decimal string in rupees (`"1899.5"`), the way Rails serialises `BigDecimal`. This covers orders, products, the cart, checkout quotes, coupons and store policies. The stored price breakdown (`orders.pricing_details`) holds the same strings; breakdowns saved before held numbers, and readers accept both.
- **Razorpay**: amounts go to and come back from the gateway in whole paise. `Inr.to_paise` and `Inr.from_paise` (`app/models/inr.rb`) are the only conversions; `Inr.format` writes `₹12,34,567.50` for emails and messages.
- **Cart totals come from the server**: `CartSummary` prices a cart (lines, subtotal, estimated shipping and GST, total, distance to free shipping). Signed-in carts include it; guest carts, kept in the browser, are priced with `POST /api/v1/cart/summary`. Checkout prices the order again for the delivery address, and that is the amount charged.
- **Frontend**: pages show the server's amounts and do no money arithmetic of their own. `src/lib/money.ts` reads amounts with `toPaise`, adds them in integer paise where a sum is unavoidable (the guest cart's saved line totals) and shows them with `formatMoney` (`₹1,899`, or `₹1,899.50`; `showPaise` for invoices and order breakdowns). Prices typed in the admin are sent exactly as typed, with at most two decimals.

---

## 🔁 Lifecycles

Every status with a lifecycle is a state machine ([AASM](https://github.com/aasm/aasm)): orders and their payment status, payments, refund operations, returns, coupon reservations, email deliveries, the store's draft/published state and review moderation. A status changes only through its machine's events (`order.ship!(actor: user)`, `payment.record_refund!(:refunded)`), each of which knows the statuses it may start from. `StatusLifecycle` (`app/models/concerns/status_lifecycle.rb`) reads the allowed changes from the events and holds any direct write to the same rules. Order events also record the order's timeline (who, from, to, why).

---

## ⚙️ Store Configuration & Theming

### Configurable Without Code Changes
- **Store Identity**: Store name, tagline, description, and uploaded logo and favicon.
- **Responsive images**: uploads are cleaned (upright, no EXIF/GPS, at most 2400px) and served as AVIF/WebP at several widths with a JPEG/PNG fallback (libvips; included in the Docker images).
- **Theme & Colors**: Primary, secondary, accent, and neutral colors mapped dynamically to CSS variables.
- **Typography**: Selectable font families and heading fonts (Inter, Outfit, Playfair, etc.).
- **Merchandising Layout**: Number of product grid columns and banner style (theme files).
- **Collections & Online store**: hand-picked or rule-based product collections with their own pages; scheduled homepage banners, an announcement bar and an ordered list of homepage sections, edited by owners and staff in the admin and recorded in the activity log.
- **Business Policies**: Free shipping threshold, flat shipping rate, tax rate (e.g. GST), return window days.
- **Payment Keys**: Razorpay Key ID, Key Secret, and Webhook Secret via `.env` or Admin Dashboard.

### Customizations Requiring Code Extensions
- Custom third-party ERP / warehouse management synchronizations.
- Bespoke 3D canvas / WebGL interactive product visualizers.
- Custom payment gateway adapters beyond Razorpay.

---

## 🚀 Client Provisioning Workflow

For the complete 12-step guide to deploying an independent, branded instance for a new client, see [CLIENT_PROVISIONING_GUIDE.md](CLIENT_PROVISIONING_GUIDE.md).

When the store is ready, hand it over with [docs/HANDOVER_CHECKLIST.md](docs/HANDOVER_CHECKLIST.md) and give the client [docs/STORE_OWNER_GUIDE.md](docs/STORE_OWNER_GUIDE.md).

Quick summary:
1. Clone the approved release tag on the client host.
2. Configure client-specific `.env` with unique secrets, domain, and Razorpay credentials.
3. Boot `docker-compose.prod.yml` and run `bin/rails db:migrate`.
4. Run `bin/rails store:bootstrap_admin` to create the client's store owner. The owner invites staff from Admin › Settings › Team.
5. Log in to the Admin Dashboard to customize colors, upload the logo, and create the product catalog.
6. Connect the client's custom domain and provision SSL certificates.