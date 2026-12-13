# Carty

Carty is a single-store ecommerce platform for Indian retailers, built with Rails 8, React Router 8 and PostgreSQL and shipped as Docker images. One codebase is deployed once per client: each store gets its own database, credentials, domain and branding.

---

## Contents

- [Architecture](#architecture)
- [Features](#features)
- [Tech stack](#tech-stack)
- [Project structure](#project-structure)
- [Local development](#local-development)
- [Tests](#tests)
- [Continuous integration](#continuous-integration)
- [Search engines and sharing](#search-engines-and-sharing)
- [Money](#money)
- [Lifecycles](#lifecycles)
- [Store configuration and theming](#store-configuration-and-theming)
- [Deploying a client store](#deploying-a-client-store)

---

## Architecture

- **One store per deployment.** Every client runs an independent deployment with its own database, secrets and domain. There is no multi-tenant routing and no data shared between stores.
- **Configured, not forked.** Brand, theme, shipping, tax and payment settings live in the database and environment variables, so client stores run the same code.
- **One codebase.** Fixes and updates are made once and rolled out to every client by deploying a new release.

---

## Features

**Storefront**
- Server-rendered product, category and collection pages with readable URLs, structured data and a sitemap.
- Typo-tolerant search and autocomplete (Typesense), falling back to PostgreSQL full-text search when Typesense is unavailable.
- Filters for price, stock, rating and the store's own product fields, and a "Top rated" sort.
- Product pages with specifications, colour and size pickers, MRP and discount display, stock levels, delivery estimates by PIN code, related and recently viewed products, and an "email me when it's back" request for sold-out sizes.
- Guest and signed-in carts, saved addresses with PIN autofill, coupons, and checkout priced on the server.
- Payments through Razorpay (cards, UPI, netbanking) and cash on delivery.
- Order history, guest order tracking, return requests, and "Buy again".
- Reviews from verified buyers (sortable, reportable, with store replies), and a wishlist saved on the server.
- About and FAQ pages written by the store owner.
- Optional AI shopping assistant using local embeddings (off unless `AI_ENABLED` is set).

**Admin**
- Products, categories, collections, homepage sections, banners and the announcement bar.
- Product fields the store defines (text, number or pick list), for all products or chosen categories, optionally offered as shop filters.
- Product CSV import and export.
- Orders: fulfilment, shipping, cancellations, returns and refunds (through Razorpay or recorded manually).
- GST tax invoices and credit notes as PDFs.
- Coupons, review moderation (approve, reject, reported reviews, replies), customers and a dashboard.
- About and FAQ pages, edited under Online store.
- Team roles (owner, staff) with an activity log of admin changes.
- Draft and published store states.

**Operations**
- Transactional email (order, shipping, return, refund, review request, back in stock) through any SMTP provider.
- Background jobs with Solid Queue, including the scheduled ones in `config/recurring.yml` (expiring unpaid orders, refund reconciliation, review request and back-in-stock emails, purging old rejected reviews).
- Encrypted, paired database and file backups with an offsite copy and a restore drill.
- Error tracking with Sentry (off until a DSN is set), and one JSON line per request in production logs (Lograge).
- nginx in front for TLS, static assets and image caching.

---

## Tech stack

| Area | Technology |
|------|------------|
| Backend API | Ruby on Rails 8.1 (API mode), Puma, Solid Queue, CanCanCan, JWT, AASM, friendly_id, Prawn, Lograge |
| Frontend | React 19, React Router 8 (framework mode, server-side rendering), Vite, TypeScript, Tailwind CSS, TanStack Query |
| Runtime | Node.js 24 for the storefront server; nginx for TLS, static assets and the reverse proxy |
| Database | PostgreSQL 15 with pgvector |
| Search | Typesense 30 (self-hosted) |
| Payments | Razorpay |
| Files and images | Active Storage (local disk or S3-compatible storage), libvips |
| Email in development | Mailpit |
| Monitoring | Sentry, Lograge (JSON request logs) |
| Containers | Docker and Docker Compose (development and production stacks) |
| Testing | Minitest, Node.js test runner, Playwright |

---

## Project structure

```text
.
├── backend-api/                   Rails 8 API
│   ├── app/                       Models, controllers, services, jobs, mailers, blueprints
│   ├── config/                    Routes, environments, initializers
│   ├── lib/tasks/                 Rake tasks (store setup, search index, storage, e2e database)
│   ├── script/                    Backup, restore and offsite-transport scripts
│   ├── test/                      Minitest suite
│   ├── Dockerfile.dev
│   └── Dockerfile.prod
├── web-app/                       React Router storefront and admin
│   ├── src/root.tsx               Document shell, providers, store settings loader
│   ├── src/routes.ts              Route table: storefront, browser-only pages, admin
│   ├── src/routes/                Route modules: loaders, metadata, redirects
│   ├── src/pages/Checkout.tsx     Checkout page: picks the step and wires the three hooks below to the screens
│   ├── src/lib/checkout.ts        Checkout rules with no React in them: form fill, validation, API payloads, quote and payment outcomes
│   ├── src/lib/storeSettings.ts   Settings page rules with no React in them: the tabs, saved store to forms, forms to save request, checks before a save
│   ├── src/lib/account.ts, customerOrders.ts   Account page rules with no React in them: the tabs, the name form, how an order reads and what it offers (pay, cancel, buy again, return)
│   ├── src/hooks/                 Data hooks; the checkout's state is useShippingForm (address and form), useOrderQuote (server price, coupon, payment method) and usePlaceOrder (order and Razorpay); the Settings page's is useStoreSettings; the account page's are useAccountTab, useProfileEdit, useCustomerOrders (with useCancelOrder, useBuyAgain, useResumePayment), useWishlistProducts and useAddressBook
│   ├── src/components/checkout/   Checkout screens: shipping step, review step, order summary
│   ├── src/components/admin/settings/   Settings tabs: store details, legal and tax, shipping, payments, store status
│   ├── src/components/account/    Account tabs: profile, orders (card, actions, details), wishlist, addresses
│   ├── tests/                     Unit tests (Node.js test runner)
│   ├── e2e/                       Browser tests (Playwright)
│   ├── Dockerfile.dev
│   └── Dockerfile.prod            Two images: storefront (Node SSR) and edge (nginx)
├── docs/                          Store owner guide, handover checklist
├── docker-compose.yml             Development stack
├── docker-compose.prod.yml        Production stack
├── nginx.server.conf              Reverse proxy and TLS configuration
├── CLIENT_PROVISIONING_GUIDE.md   Deploying a new client store
├── DISASTER_RECOVERY_RUNBOOK.md   Backups, offsite copies and restoring a store
├── CARTY_ADDRESS_INTELLIGENCE_AND_DELIVERY_ARCHITECTURE.md   How addresses, PIN lookup and serviceability work
├── CARTY_BATCH_2B_REFUND_RECONCILIATION_DESIGN.md            Design of the Razorpay refund reconciliation
└── Makefile                       Developer shortcuts
```

---

## Local development

### Prerequisites

- [Docker Desktop](https://www.docker.com/) (running)
- Git
- Node.js 24, only for running the Playwright tests from the host

### 1. Start the stack

```bash
docker compose up --build -d
```

This starts PostgreSQL, the Rails API (with Solid Queue running inside Puma, so scheduled jobs and emails work), the React Router dev server (Vite), Typesense and Mailpit. In production, jobs run in their own `worker` container instead.

### 2. Set up the database and search index

```bash
docker compose exec backend bin/rails db:prepare db:seed
```

```bash
docker compose exec backend bin/rails search:reindex
```

Products are kept in sync with the search index as they change; run `search:reindex` again only after resetting the database or Typesense volume.

With the AI assistant on, the spell corrector reads a word list built from the catalogue (`catalog_words`), refreshed a minute after product changes and hourly. After upgrading, build it once with `bin/rails ai:catalog_words:refresh`; until then the corrector reads the products directly, so nothing breaks, only slower on large catalogues.

### 3. Sign in as the store owner

`db:seed` created the store owner from `ADMIN_INITIAL_EMAIL` and `ADMIN_INITIAL_PASSWORD` in `backend-api/.env`. The owner can then invite staff from Admin › Settings › Team. In production no owner is seeded; it is created with `store:bootstrap_admin` (see the [provisioning guide](CLIENT_PROVISIONING_GUIDE.md)).

### 4. Open the app

| Service | URL | Notes |
|---------|-----|-------|
| Storefront and admin | [http://localhost:5173](http://localhost:5173) | Vite with hot reload; proxies `/api` to Rails |
| Backend API | [http://localhost:3000](http://localhost:3000) | Rails API |
| Health check | [http://localhost:3000/up](http://localhost:3000/up) | Returns 200 when the API is up |
| Mailpit | [http://localhost:8025](http://localhost:8025) | Every email the app sends in development |
| PostgreSQL | `localhost:5434` | User `postgres`, password `password` |

---

## Tests

### Backend

```bash
docker compose exec backend bin/rails test
```

Typesense is off in tests unless a test supplies a client, so the suite does not need the search server.

### Frontend

```bash
docker compose exec frontend npm test
```

### Typecheck, build and bundle check

`build` runs the typecheck for the app first; `typecheck` also covers the Playwright tests.

```bash
docker compose exec frontend npm run typecheck
```

```bash
docker compose exec frontend npm run build
```

Then check what shoppers download: no storefront page may load admin code, and each stays within a 232 KB (gzip) JavaScript budget.

```bash
docker compose exec frontend npm run check:bundle
```

### Browser tests (Playwright)

Walks through the real storefront and admin against a separate, freshly seeded database (`ecommerce_e2e`), with Razorpay replaced by a local fake. The specs in `web-app/e2e/` cover checkout (guest, signed in, cash on delivery, online payment, coupons), fulfilment, cancellations, returns and refunds, session renewal, wishlist, search suggestions, reviews, filters, sold-out follow-ups, buy again, product pickers and the About and FAQ pages. They run in file-name order and share one database, so a spec that places an order or saves an address must sort after the checkout specs (hence `reorder.spec.ts`). Run it from the host with the `db` container up; the API starts in a temporary `backend` container. One-time setup: `npx playwright install chromium`.

```bash
docker compose up -d db
```

```bash
cd web-app && npm run test:e2e
```

---

## Continuous integration

GitHub Actions (`.github/workflows/ci.yml`) runs on every pull request into `main` and on every push to `main`:

| Job | What it checks |
|-----|----------------|
| Backend Tests & Resiliency | The full Rails test suite against PostgreSQL, including the backup and restore drill |
| Frontend Tests & Production Build | ESLint, unit tests, typecheck, production build, bundle check |
| Checkout in a Browser (Playwright) | The whole browser suite in Chromium (the job keeps its original name) |
| Operations & Security Scripts Syntax | Syntax of the backup scripts, and that the production compose file is valid |
| Security Quality Gates (Brakeman & RuboCop) | Static security analysis, lint, and a scan of Ruby gems and shipped npm packages for known vulnerabilities |
| Production Images (build and start) | Builds the production images, migrates a new database, and starts the API and job worker |

---

## Search engines and sharing

Storefront pages are rendered on the server, so search engines and link previews (WhatsApp, Facebook, X) get the full page:

- **Readable URLs**: `/products/linen-shirt`, `/categories/shirts`, `/collections/monsoon`. Slugs come from the name, stay the same when a product is renamed, and old addresses (including `/product/:id`) redirect permanently.
- **Metadata**: title, description, canonical URL, Open Graph and Twitter tags on every page; schema.org JSON-LD for products (price, stock, rating), breadcrumbs, category and collection lists, and the store itself.
- **Sitemap and robots**: `/sitemap.xml` lists every page (including About and FAQ once they are written), category, collection and product (with images); `/robots.txt` keeps crawlers out of cart, checkout, account and admin pages. Both come from the backend.
- **What stays out of search**: cart, checkout, account, sign-in and admin pages render in the browser only and are marked `noindex`, as are search results and multi-category filters. Missing pages answer with a real 404.
- **Draft stores** are not indexed at all: `robots.txt` disallows everything and the sitemap is empty until the store is published.

### Draft and published

A new store starts as a **draft**. The public sees a "coming soon" page with the store's name, logo and colours (HTTP 503 with `Retry-After`); sign-in, password reset, invitations and the admin stay open. The store team, signed in, sees the store as it will look, under a preview notice. The owner publishes it from Admin › Settings › Store status once the legal details are filled in.

---

## Money

Amounts are exact everywhere; floating-point numbers never carry money.

- **Database and Ruby**: `decimal(12, 2)` columns and `BigDecimal`, rounded half-up to the paisa (`ROUND_HALF_UP`). `PricingService`, `GstCalculator`, `ShippingCalculator` and the coupon checks return `BigDecimal`.
- **API**: every amount is a decimal string in rupees (`"1899.5"`), the way Rails serialises `BigDecimal`. This covers orders, products, the cart, checkout quotes, coupons and store policies. The stored price breakdown (`orders.pricing_details`) holds the same strings; breakdowns saved before held numbers, and readers accept both.
- **Razorpay**: amounts go to and come back from the gateway in whole paise. `Inr.to_paise` and `Inr.from_paise` (`app/models/inr.rb`) are the only conversions; `Inr.format` writes `₹12,34,567.50` for emails and messages.
- **Cart totals come from the server**: `CartSummary` prices a cart (lines, subtotal, estimated shipping and GST, total, distance to free shipping). Signed-in carts include it; guest carts, kept in the browser, are priced with `POST /api/v1/cart/summary`. Checkout prices the order again for the delivery address, and that is the amount charged.
- **Frontend**: pages show the server's amounts and do no money arithmetic of their own. `src/lib/money.ts` reads amounts with `toPaise`, adds them in integer paise where a sum is unavoidable (the guest cart's saved line totals) and shows them with `formatMoney` (`₹1,899`, or `₹1,899.50`; `showPaise` for invoices and order breakdowns). Prices typed in the admin are sent exactly as typed, with at most two decimals.

---

## Lifecycles

Every status with a lifecycle is a state machine ([AASM](https://github.com/aasm/aasm)): orders and their payment status, payments, refund operations, returns, coupon reservations, email deliveries, the store's draft/published state and review moderation. A status changes only through its machine's events (`order.ship!(actor: user)`, `payment.record_refund!(:refunded)`), each of which knows the statuses it may start from. `StatusLifecycle` (`app/models/concerns/status_lifecycle.rb`) reads the allowed changes from the events and holds any direct write to the same rules. Order events also record the order's timeline (who, from, to, why).

---

## Store configuration and theming

### Configurable without code changes

- **Store identity**: name, tagline, description, logo and favicon.
- **Responsive images**: uploads are cleaned (upright, no EXIF/GPS, at most 2400px) and served as AVIF/WebP at several widths with a JPEG/PNG fallback.
- **Theme and colours**: primary, secondary, accent and neutral colours, applied as CSS variables. Set by the developer in a theme file (`backend-api/config/themes/`, applied with `bin/rails "store:apply_theme[name]"`), not in the admin.
- **Typography**: body and heading fonts (Inter, Outfit, Playfair and others), also in the theme file.
- **Merchandising**: product grid columns and banner style (theme file); hand-picked or rule-based collections; scheduled homepage banners, an announcement bar and an ordered list of homepage sections, all edited in the admin and recorded in the activity log.
- **Business policies**: free shipping threshold, flat shipping rate, GST rate, return window, delivery times, PIN codes you don't deliver to, and review-request emails.
- **Pages**: About and FAQ.
- **Payments**: cash on delivery is switched on in the admin. The Razorpay key ID, key secret and webhook secret are deployment configuration: set them in `.env`; the admin only shows their status.

### Changes that need code

- Integrations with a client's ERP or warehouse system.
- Payment gateways other than Razorpay.
- Custom interactive product viewers (3D, WebGL).

---

## Deploying a client store

[CLIENT_PROVISIONING_GUIDE.md](CLIENT_PROVISIONING_GUIDE.md) covers every step of setting up a new client. Hand the finished store over with [docs/HANDOVER_CHECKLIST.md](docs/HANDOVER_CHECKLIST.md) and give the client [docs/STORE_OWNER_GUIDE.md](docs/STORE_OWNER_GUIDE.md). Restores are covered in [DISASTER_RECOVERY_RUNBOOK.md](DISASTER_RECOVERY_RUNBOOK.md).

In short:

1. Check out the approved release tag on the client's host.
2. Write the client's `.env`: unique secrets (including `TYPESENSE_API_KEY`), domain, SMTP and Razorpay credentials.
3. Build the images, run `bin/rails db:migrate` in a one-off backend container, start `docker-compose.prod.yml`, then run `bin/rails search:reindex`. Later updates follow "Updating the store" in the guide (release tag, backup, migrate, start).
4. Run `bin/rails store:bootstrap_admin` to create the store owner, who invites staff from Admin › Settings › Team.
5. Apply the store's theme file (`store:apply_theme`), then upload the logo and add the catalogue in the admin.
6. Point the client's domain at the host, issue TLS certificates and publish the store.
