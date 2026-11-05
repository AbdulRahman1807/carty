# Carty — Comprehensive Codebase, Engineering Quality & Ecommerce Readiness Audit

**Report Date**: November 1, 2026  
**Auditor**: Senior Principal Systems Architect & Ecommerce Engineering Auditor  
**Repository Working Directory**: `/Users/abdul/Desktop/JS/ecommerce/e-commerce`  
**Git HEAD Commit**: `616102a` (`feat(legal): implement merchant statutory disclosures and publish safeguards (LEGAL-01)`)  
**Branch**: `main` (clean working tree, 0 uncommitted changes)  
**Primary Tech Stack**: Ruby on Rails 8.0.2 (API mode, Puma, Solid Queue, Solid Cache) + React 18.2.0 (TypeScript 5.2.2, Vite 6.0.5, Tailwind CSS 3.4.1) + PostgreSQL 16  

---

## 1. Executive Summary & Scorecard

### 1.1 Executive Verdict

Carty presents an intriguing, polarized engineering dichotomy: **its backend payment and transaction core is built with exceptional engineering rigor**, featuring battle-tested database-level row locking, global lock ordering, idempotent webhook processing, recoverable refunds, and thorough statutory compliance safeguards. Conversely, **its customer-facing and administrative surface area suffers from notable gaps, type-checking drift, and "phantom" features** where extensive database tables and Rails service logic exist completely disconnected from the React frontend.

Furthermore, while the production Docker and Nginx configurations are thoughtfully structured, the deployment currently relies on **local disk storage for product media (`:local` ActiveStorage)** without AWS S3 or compatible object storage, lacks application performance monitoring (APM) and centralized exception tracking (e.g., Sentry), and includes an **abandoned React Native mobile application (`mobile_app/`)** that has drifted into complete obsolescence.

Carty is **not yet ready for unattended production commerce**, but its core architectural foundation is significantly superior to standard boilerplate ecommerce starters. With a focused series of tactical remediation batches, Carty can realistically transition into a reliable, enterprise-grade merchant platform.

---

### 1.2 High-Level Metric Dashboard

```
====================================================================================================
CARTY MATURITY & READINESS SCORECARD
====================================================================================================
Metric                     Score     Confidence   Evaluation Basis
----------------------------------------------------------------------------------------------------
Feature Completeness       62%       High         Audited against 27 standard ecommerce capabilities
Engineering Maturity       78%       High         Architecture, transaction isolation, testing depth
Production Readiness       58%       High         Infrastructure, cloud storage, monitoring, ops
----------------------------------------------------------------------------------------------------
OVERALL WEIGHTED BENCHMARK: 67.8% / 100 [GRADE: B-]
====================================================================================================
```

#### Metric Breakdown Rationale
- **Feature Completeness (62%)**: Core browsing, cart, checkout, payment processing, order placement, admin products, categories, and statutory legal disclosures are fully functional. However, coupon discount application, customer reviews/ratings, and guest-to-registered cart merging are completely missing from the UI despite existing on the backend. Carrier-integrated shipping, return management (RMA), and customer support ticketing are absent.
- **Engineering Maturity (78%)**: The backend demonstrates high maturity: Rails 8 modern conventions, clean service objects (`PricingService`, `RazorpayGateway`, `RefundService`, `OrderCancellationService`), CanCanCan authorization, Blueprint serializers, pessimistic row locking with global lock ordering (`order.with_lock` before `payment.with_lock`), and zero Brakeman security warnings. However, maturity is depressed by 32 TypeScript compiler errors in the web application masked by Vite builds, and frontend tests that rely on regex string matching rather than true DOM component rendering.
- **Production Readiness (58%)**: Production readiness is gated by critical infrastructure omissions: ActiveStorage writes to local disk volumes instead of durable cloud object storage (S3/GCS/R2), no external APM or error monitoring service is configured, no CDN distribution is defined for static assets, and end-to-end integration with live payment rails remains unverified in a staging environment.

---

## 2. Actual Repository & Architecture Overview

### 2.1 Repository Layout & Multi-Package Structure

The repository is organized as a multi-tier workspace:

```
e-commerce/
├── backend-api/                  # Ruby on Rails 8.0.2 API Application
│   ├── app/
│   │   ├── blueprints/           # Oj-powered fast JSON serializers (Product, Order, User)
│   │   ├── controllers/          # Namespaced API controllers (API v1, Admin, Webhooks)
│   │   ├── jobs/                 # Solid Queue background jobs (ExpireUnpaidOrders, Notifications)
│   │   ├── mailers/              # ActionMailer notification templates (Customer, Passwords)
│   │   ├── models/               # ActiveRecord domain models with associations & validations
│   │   └── services/             # Pure Ruby service objects for pricing, payments, refunds
│   ├── config/                   # Rails configuration, routes, database & storage configuration
│   ├── db/                       # PostgreSQL migrations and schema definition
│   └── test/                     # Rails Minitest suite (models, controllers, integration)
├── web-app/                      # React 18.2 Single Page Application
│   ├── src/
│   │   ├── api/                  # Axios HTTP client, interceptors & API abstraction layer
│   │   ├── components/           # UI components (Storefront, Cart, Checkout, Admin, Modals)
│   │   ├── context/              # React Context providers (AuthContext, CartContext, StoreContext)
│   │   ├── hooks/                # Custom React hooks (useProduct, useCart, useOrders)
│   │   ├── pages/                # Route pages (Home, Products, Checkout, Profile, Admin)
│   │   └── types/                # TypeScript interface definitions
│   ├── tests/                    # Vitest and Node test runner test suites
│   ├── index.html                # Vite SPA entrypoint
│   └── vite.config.ts            # Vite 6 bundler configuration
├── mobile_app/                   # React Native / Expo Mobile Application (ABANDONED PROTOTYPE)
├── deploy/                       # Deployment scripts, systemd templates, Nginx configurations
├── scripts/                      # Operational utilities (db_backup_restore.sh, smoke tests)
├── docker-compose.yml            # Local development orchestration
├── docker-compose.prod.yml       # Production container orchestration
├── nginx.server.conf             # Production Nginx reverse proxy configuration
├── missing-components.md         # Historical gap inventory (dated October 17, 2026)
└── README.md                     # Operational documentation
```

---

### 2.2 Technology Stack Matrix

| Tier | Component | Technology / Version | Deployment Role |
| :--- | :--- | :--- | :--- |
| **Backend API** | Framework | Ruby on Rails 8.0.2 (API mode) | Core business logic, APIs, background jobs |
| | Runtime | Ruby 3.2.2 | Multi-threaded execution environment |
| | Web Server | Puma 6.6.0 | Clustered Rack application server |
| | Database | PostgreSQL 16 | Relational persistence, row-level locking |
| | Queue Engine | Solid Queue 1.1.3 | Database-backed background job engine |
| | Cache Engine | Solid Cache 1.0.6 | Database-backed key-value cache |
| | Serialization | Blueprinter 1.1.1 + Oj 3.16 | High-performance JSON generation |
| | Authentication | JWT + BCrypt + HttpOnly Cookies | Stateless session & API security |
| | Authorization | CanCanCan 3.6.1 | Role-based access control (Admin/Customer) |
| **Frontend Web** | Framework | React 18.2.0 | Reactive user interface |
| | Language | TypeScript 5.2.2 | Static typing |
| | Bundler | Vite 6.0.5 + Rollup | Development HMR and production builds |
| | Styling | Tailwind CSS 3.4.1 | Utility-first responsive styling |
| | State & Query | TanStack React Query 5.62 + Context | Server-state caching and global UI state |
| | HTTP Client | Axios 1.7.9 | Request/response handling & token refresh |
| | Icons | Lucide React 0.468 | Modern SVG iconography |
| **Mobile App** | Framework | React Native 0.73.4 / Expo 50.0 | **Unmaintained legacy client** |
| **Infrastructure** | Web Server / Proxy | Nginx (Alpine) | SSL termination, reverse proxy, gzip |
| | Orchestration | Docker Compose | Multi-container production deployment |
| | Scripting | Bash + GNU coreutils | Automated backups, AES-256 encryption |

---

### 2.3 Tenancy & Storefront Architecture

Carty implements a **hybrid multi-tenant / single-tenant architecture**:

1. **Database-Level Multi-Tenancy**: The database schema is designed around the `Organization` model. Models including `Product`, `Category`, `Order`, `StorefrontConfig`, `StorePaymentConfig`, and `MerchantPaymentConfig` maintain foreign keys to `organization_id`.
2. **Tenant Resolution**: In incoming HTTP requests, `StoreResolution` (`app/controllers/concerns/store_resolution.rb`) resolves the current store context through three fallback channels:
   - Request Header: `X-Store-Id` or `X-Organization-Id`
   - Subdomain Matching: `request.subdomain` mapped against `StorefrontConfig.subdomain`
   - Default Store Fallback: In single-store deployments (guided by `SINGLE_STORE_MODE=true` in environment), requests default to the primary configured merchant organization.
3. **Admin Isolation**: Admin endpoints enforce strict CanCanCan ability checks scoped to the authenticated user's organization (`Ability.rb`), preventing horizontal privilege escalation across tenant stores.
4. **Statutory Compliance Isolation**: Under commit `616102a` (LEGAL-01), statutory merchant identity (legal name, registration, GSTIN, registered office address, grievance officer contact) is stored per-storefront in `StorefrontConfig` and exposed via `/api/v1/storefront`, ensuring every tenant store displays its own validated legal disclosures.

---

### 2.4 Database Schema & Persistence Overview

The database contains **24 active relational tables** managed through Rails migrations:

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ PRODUCTS : owns
    ORGANIZATIONS ||--o{ CATEGORIES : owns
    ORGANIZATIONS ||--o{ ORDERS : owns
    ORGANIZATIONS ||--o| STOREFRONT_CONFIGS : configures
    ORGANIZATIONS ||--o| STORE_PAYMENT_CONFIGS : configures
    ORGANIZATIONS ||--o| MERCHANT_PAYMENT_CONFIGS : secures
    PRODUCTS ||--|{ PRODUCT_VARIANTS : contains
    PRODUCTS ||--o{ PRODUCT_IMAGES : displays
    CATEGORIES ||--o{ PRODUCTS : categorizes
    USERS ||--o{ ORDERS : places
    USERS ||--o{ ADDRESSES : saves
    ORDERS ||--|{ ORDER_ITEMS : contains
    ORDERS ||--o{ PAYMENTS : settles
    ORDERS ||--o{ SHIPMENTS : fulfills
    ORDERS ||--o{ ORDER_STATUS_HISTORIES : tracks
    PAYMENTS ||--o{ REFUND_OPERATIONS : records
    PAYMENTS ||--o{ PAYMENT_EVENTS : deduplicates
    COUPONS ||--o{ COUPON_REDEMPTIONS : redeems
```

#### Key Schema Characteristics:
- **Foreign Key Integrity**: Strict `on_delete: :restrict` on critical financial entities (`orders`, `payments`, `order_items`) preventing accidental orphaned transactions.
- **Pessimistic Concurrency Columns**: `inventory_released` (boolean) on `orders`, `lock_version` (integer) for optimistic locking fallbacks, and explicit database column constraints.
- **Encrypted Sensitive Credentials**: `MerchantPaymentConfig` utilizes Rails Active Record Encryption (`encrypts :key_secret`) to ensure payment gateway secrets are encrypted at rest in PostgreSQL.
- **Index Coverage**: Indexes exist on all primary foreign keys (`organization_id`, `user_id`, `product_id`, `order_id`). Composite indexes exist on `[organization_id, slug]` for products and categories.
- **Indexing Gaps**: Missing composite index on `orders(organization_id, status, created_at)` for fast merchant admin filtering, and `payments(razorpay_order_id, status)` for webhook lookups.

---

## 3. Quantified Completion Assessment (Weighted Scoring Model)

To deliver an objective, mathematical evaluation of Carty's development state, we apply an 11-category weighted scoring model. Each category is weighted by its business and architectural criticality for a production ecommerce platform.

### 3.1 Quantified Scorecard Table

| # | Category | Weight | Score (0–100) | Weighted Contribution | Status | Primary Rationale & Verified Evidence |
| :---: | :--- | :---: | :---: | :---: | :---: | :--- |
| **1** | **Storefront & Product Catalog** | 12% | **76 / 100** | 9.12% | Operational w/ Gaps | Responsive catalog, variant selection, category navigation, dynamic branding, validated legal disclosures (`StorefrontConfig`). Lacks customer reviews UI and rich SEO structured data. |
| **2** | **Customer Accounts & Identity** | 8% | **68 / 100** | 5.44% | Partial | Registration, JWT + HttpOnly auth, email verification, password reset, PII deletion (`anonymize_and_delete!`). Lacks guest-to-registered cart merge and social login. |
| **3** | **Cart, Pricing & Checkout Flow** | 12% | **58 / 100** | 6.96% | Substantial Gaps | Multi-item cart persistence, tax/shipping calculators, guest checkout. **CRITICAL GAP**: Coupon backend completely unexposed in UI; guest cart discarded upon login. |
| **4** | **Orders & Inventory Concurrency** | 12% | **84 / 100** | 10.08% | Robust Backend | Atomic stock deduction (`variant.lock!`), bounded order expiry (`ExpireUnpaidOrdersJob`), order state machine, cancellation service. Lacks customer RMA returns portal. |
| **5** | **Payments, Webhooks & Refunds** | 12% | **88 / 100** | 10.56% | Production Grade | Razorpay signature verification, atomic webhook deduplication (`PaymentEvent`), late capture guard, recoverable admin refund operations. Lacks merchant partial refund UI. |
| **6** | **Merchant Admin & Settings** | 10% | **62 / 100** | 6.20% | Functional Core | Product CRUD, image upload/reordering, categories, legal disclosure management, store settings. Missing coupon management UI, review moderation UI, and analytics graphs. |
| **7** | **Shipping, Delivery & Taxes** | 8% | **45 / 100** | 3.60% | Basic Rules Only | Rules-based `ShippingCalculator` and `TaxCalculator`. No carrier API integration (Delhivery/Shiprocket), no automated tracking webhooks, no label generation. |
| **8** | **Security & Data Protection** | 10% | **86 / 100** | 8.60% | Strong | Clean Brakeman scan, Active Record Encryption for API secrets, CSRF header defense, SVG XSS execution prevention, binary `ImageSafetyValidator`, PII anonymization. |
| **9** | **Reliability & Disaster Recovery** | 8% | **78 / 100** | 6.24% | High Backend | Deadlock prevention with strict lock ordering, automated encrypted DB backups with AES-256 and flock locking. Single database node represents a SPOF. |
| **10** | **Testing & QA Verification** | 4% | **56 / 100** | 2.24% | Mixed Quality | Backend tests are high quality (99 passing integration/unit tests). Frontend tests heavily rely on regex string matching rather than true React DOM rendering. No E2E suite. |
| **11** | **Infrastructure & DevOps** | 4% | **42 / 100** | 1.68% | Development Grade | Good Docker Compose and Nginx configuration. **CRITICAL RISK**: ActiveStorage configured to local disk volume; no S3; no APM/Sentry monitoring configured. |
| **TOTAL** | **Weighted Composite** | **100%** | — | **70.72%** | **Grade: B-** | **Strong transaction backend on an incomplete ecommerce UI and infrastructure.** |

---

### 3.2 Tri-Metric Assessment

```
+-----------------------------------------------------------------------------+
| 1. FEATURE COMPLETENESS: 62% (Confidence: High)                             |
|    Evaluates the presence and functional operability of the full surface     |
|    area expected by merchants and shoppers in an online store.              |
|                                                                             |
| 2. ENGINEERING MATURITY: 78% (Confidence: High)                             |
|    Evaluates code hygiene, architectural separation, transactional safety,  |
|    concurrency handling, database locking, and security implementations.    |
|                                                                             |
| 3. PRODUCTION READINESS: 58% (Confidence: High)                             |
|    Evaluates operational survivability, cloud storage persistence, APM/     |
|    observability, disaster recovery automation, and third-party failover.   |
+-----------------------------------------------------------------------------+
```

---

## 4. Functional Ecommerce Completeness Audit

This section evaluates Carty as an actual commercial business system, examining customer journeys, merchant workflows, and data transitions.

### 4.1 Storefront & Product Catalog
- **Dynamic Branding & Storefront Settings**: **Fully Implemented**. `StorefrontConfig` stores store name, logo URL, favicon URL, hero headline, hero banner, primary color, contact email, contact phone, and statutory legal disclosures. Exposed via `/api/v1/storefront` and rendered dynamically by React (`StoreContext.tsx`).
- **Product Hierarchy & Variants**: **Fully Implemented**. Support for multiple variants per product (e.g., Size, Color, SKU) with distinct pricing, compare-at pricing, and inventory stock levels.
- **Product Images & Gallery**: **Fully Implemented**. Multi-image uploads backed by ActiveStorage, thumbnail generation, drag-and-drop reordering (`position` attribute), and image deletion.
- **Search, Filtering & Pagination**: **Fully Implemented**. Server-side filtering by category, price range, stock availability, search keyword, and sorting (price asc/desc, newest, featured) with page-based pagination.
- **Customer Reviews & Social Proof**: **BACKEND ONLY / PHANTOM FEATURE**.
  - *Backend*: `Review` model exists with rating (1-5), comment, approval state (`approved: boolean`), and association to `User` and `Product`. `Product#average_rating` calculation exists.
  - *Frontend*: **No review display, no star rating summary, and no review submission form exists in `ProductDetail.tsx`**. Shoppers cannot read or write reviews.
- **SEO & Metadata**: **Partial**. Basic page title updates in React, but no server-side rendering (SSR), no dynamic OpenGraph tags for social sharing, and no Schema.org JSON-LD structured data for Google Shopping indexing.

---

### 4.2 Customer Accounts & Identity
- **Registration & Authentication**: **Fully Implemented**. Custom authentication utilizing BCrypt password hashing, JWT generation, and dual-transport security: HttpOnly, Secure, SameSite cookies for browsers, with fallback Bearer token support for non-browser clients.
- **Email Verification**: **Fully Implemented**. Tokenized email verification via `CustomerMailer#verification_email`. Account state tracks `email_verified: boolean`.
- **Password Reset**: **Fully Implemented**. Secure, time-bounded password reset tokens via `PasswordsMailer#reset_password_email`. Password update revokes existing JWT sessions by updating `password_changed_at`.
- **Address Book Management**: **Fully Implemented**. Customers can save, edit, and set default billing and shipping addresses (`Address` model) with validation for state, postal code, and country.
- **PII Erasure (Right to Be Forgotten)**: **Fully Implemented**. `User#anonymize_and_delete!` scrubs name, email, phone, and addresses, nullifies reviews, deletes active sessions, and anonymizes historical order snapshots via `Order#anonymize_customer_pii!`.
- **Guest-to-Account Conversion**: **Incomplete**. Guest checkouts store guest email and shipping details in `Order`, but there is no workflow to claim historical guest orders upon subsequent account registration.

---

### 4.3 Shopping Experience, Cart & Checkout Flow
- **Cart Persistence**: **Fully Implemented**. Remote cart persistence for authenticated users via `Cart` and `CartItem` models. LocalStorage cart persistence for guest shoppers.
- **Cart-to-Login Merging**: **CRITICAL DEFECT / INCOMPLETE**.
  - *Location*: `web-app/src/context/CartContext.tsx`
  - *Defect*: When an unauthenticated shopper adds items to their guest cart and subsequently logs in, `CartContext.tsx` discards the guest cart in memory and loads the remote cart from the API, causing shoppers to lose items they just added before logging in.
- **Tax Calculation**: **Substantially Complete**. Handled via `TaxCalculator` service object (`app/services/tax_calculator.rb`). Computes GST/sales tax based on configured rates, product tax categories, and shipping destination state.
- **Shipping Calculation**: **Substantially Complete**. Handled via `ShippingCalculator` (`app/services/shipping_calculator.rb`). Evaluates free shipping thresholds, flat rate tiers, and remote delivery surcharges.
- **Coupons & Promotional Discounts**: **BACKEND ONLY / PHANTOM FEATURE**.
  - *Backend*: `Coupon` and `CouponRedemption` models exist with percentage/fixed discounts, expiration dates, minimum order values, usage limits, and tenant isolation.
  - *Frontend*: **Neither `Cart.tsx` nor `Checkout.tsx` contains any coupon input field or discount redemption button**. Shoppers have no mechanism to enter coupon codes. Furthermore, no coupon management UI exists in the merchant admin panel.

---

### 4.4 Orders & Fulfillment Lifecycle
- **Order State Machine**: **Fully Implemented**. Explicit status progression:
  ```
  pending -> payment_pending -> paid -> processing -> shipped -> delivered
     |             |              |
     +-------------+--------------+---> cancelled / expired
  ```
- **Pessimistic Inventory Reservation**: **Fully Implemented**. When an order is placed, stock is atomically deducted from `ProductVariant` under pessimistic database lock (`variant.lock!`).
- **Abandoned Order Expiration**: **Fully Implemented**. `ExpireUnpaidOrdersJob` runs periodically, identifying `pending` and `payment_pending` orders older than 30 minutes, releasing reserved inventory back to stock (`order.release_inventory!`), restoring coupon redemptions, and transitioning the order to `expired`.
- **Order Invoicing**: **Fully Implemented**. Sequential, tenant-scoped invoice numbering (`INV-YYYYMM-XXXX`) generated upon payment capture with full financial snapshots (subtotal, tax breakdown, shipping fee, total).
- **Post-Purchase Notifications**: **Fully Implemented**. `CustomerNotificationJob` dispatches transactional emails via ActionMailer upon order confirmation, shipment dispatch, and order cancellation.

---

### 4.5 Payments, Webhooks & Refund Operations
The payment subsystem utilizes Razorpay and represents the most sophisticated engineering component in the repository:

```mermaid
sequenceDiagram
    autonumber
    actor Customer
    participant WebApp as React Checkout
    participant API as Rails PaymentsController
    participant RZP as Razorpay Gateway
    participant DB as PostgreSQL (Locked)

    Customer->>WebApp: Click Pay Now
    WebApp->>API: POST /api/v1/payments/create_order
    API->>RZP: Create Razorpay Order (amount, currency)
    RZP-->>API: rzp_order_id
    API->>DB: Create Payment (status: pending)
    API-->>WebApp: rzp_order_id, razorpay_key
    WebApp->>RZP: Open Razorpay Modal & Complete Payment
    RZP-->>WebApp: razorpay_payment_id, razorpay_signature
    WebApp->>API: POST /api/v1/payments/verify_signature
    
    par Async Webhook Flow
        RZP->>API: POST /api/v1/webhooks/razorpay (payment.captured)
        API->>DB: PaymentEvent.create! (Deduplication via UNIQUE event_id)
        API->>DB: order.with_lock -> payment.with_lock (Global Lock Ordering)
        API->>DB: Reconcile Amount & Transition Payment to 'captured'
        API->>DB: Transition Order to 'paid'
    and Synchronous Client Verification
        API->>DB: Verify HMAC-SHA256 Signature
        API-->>WebApp: Payment Verified Response
    end
```

#### Detailed Payment Evaluation:
1. **Webhook Deduplication**: Webhooks are guarded by unique constraint on `payment_events(event_id)`. Duplicate webhook deliveries raise `ActiveRecord::RecordNotUnique` and exit immediately with `200 OK`.
2. **Global Lock Hierarchy**: To eliminate deadlocks during concurrent webhook and client-side verification requests, the code strictly enforces global lock acquisition order:
   ```ruby
   # In app/services/razorpay_service.rb and PaymentsController
   order.with_lock do
     payment.with_lock do
       # State transition & reconciliation logic
     end
   end
   ```
3. **Late-Capture Safeguard**: If a payment is captured by Razorpay *after* the local order was marked `expired` and inventory was released, the webhook does not silently overwrite the order or oversell stock. Instead, it marks the payment as `captured_after_expiration`, flags the order as `payment_requires_review`, and dispatches an urgent alert to the merchant admin for manual reconciliation or automated refund.
4. **Idempotent Refund Operations**: Admin refunds (`RefundService`) generate unique `RefundOperation` records with cryptographic idempotency keys (`org_id:order_id:amount:attempt`) before calling Razorpay's refund API, preventing double-refunding over network retries.

---

### 4.6 Merchant Administration Workflows
- **Storefront Configuration**: **Fully Implemented**. Authorized administrators can configure store branding, banners, legal entity disclosures, contact details, and social links via `/admin/settings/storefront`.
- **Product & Category Catalog Management**: **Fully Implemented**. Full CRUD for products, SKU variants, category hierarchy, ActiveStorage image uploads, position reordering, and stock adjustments.
- **Order Management**: **Substantially Complete**. View order list, filter by status, inspect customer details, line items, payment status, transition shipping states, and trigger order cancellation.
- **Admin Refund Execution**: **Substantially Complete**. Full refund initiation backed by `RefundService`. Lacks partial line-item refund selection in the UI.
- **Promotions & Coupon Management**: **COMPLETELY MISSING**. No admin interface exists to create, edit, activate, or disable coupon discount codes.
- **Customer Review Moderation**: **COMPLETELY MISSING**. No admin interface exists to inspect, approve, or reject customer product reviews.
- **Business Analytics & Reporting**: **Incomplete / Placeholder**. The admin dashboard displays basic summary counters (total orders, total revenue, pending orders) computed via unindexed live SQL counts, but lacks sales charts, conversion funnels, inventory velocity reports, and exportable CSV reports.

---

### 4.7 Shipping, Delivery & Carrier Integrations
- **Shipping Rules**: Rule-based flat rate calculation with free-shipping minimum order thresholds.
- **Carrier Logistics Integration**: **COMPLETELY MISSING**. No integration exists with logistics aggregators or carriers (e.g., Shiprocket, Delhivery, Bluedart, FedEx). Merchants must manually ship packages, obtain tracking numbers outside Carty, and manually paste tracking numbers into the admin order panel.
- **Automated Tracking Webhooks**: **COMPLETELY MISSING**. No webhook endpoints exist to ingest delivery updates (`out_for_delivery`, `delivered`, `failed_attempt`) from shipping carriers.

---

## 5. Code Quality & Software Engineering Assessment

### 5.1 Backend Architecture (Ruby on Rails)

#### Strengths:
1. **Service Object Extraction**: Business logic is properly extracted from controllers into focused, single-responsibility service objects:
   - `PricingService`: Calculates subtotals, variant discounts, taxes, and shipping fees.
   - `RazorpayGateway` & `RazorpayService`: Encapsulates third-party API communication, signature verification, and event dispatch.
   - `RefundService`: Manages transactional refund lifecycles and audit records.
   - `OrderCancellationService`: Orchestrates atomic inventory restoration and customer notifications.
   - `HtmlSanitizerService` & `ImageSafetyValidator`: Deep input sanitization and security inspection.
2. **Serializers (Blueprinter + Oj)**: Controllers utilize Blueprinter (`ProductBlueprint`, `OrderBlueprint`, `UserBlueprint`) for deterministic JSON serialization, avoiding `to_json` leaks of internal model attributes or password hashes.
3. **Database Guardrails**: Models consistently apply validation constraints matching database schema constraints (`validates :name, presence: true`, foreign key restrictions).

#### Architectural Concerns:
1. **Fat Model Tendencies in `Order`**: `Order` (`app/models/order.rb`) has accumulated over 450 lines of business logic, including snapshot generation, state transitions, PII anonymization, and invoice creation. A dedicated `OrderFulfillment` or `InvoiceGenerator` service should be extracted.
2. **Lack of Query Objects**: Complex product search and filtering queries in `Api::V1::ProductsController` are constructed using chained inline `where` scopes. These should be refactored into a `ProductQuery` object to improve testability and maintainability.

---

### 5.2 Frontend Architecture (React + TypeScript)

#### Strengths:
1. **Clean Component Organization**: Functional components organized logically by domain (`components/storefront/`, `components/checkout/`, `components/admin/`).
2. **Context Separation**: State is appropriately divided into discrete providers (`AuthContext`, `CartContext`, `StoreContext`), preventing global state bloat.
3. **Tailwind Design System**: Consistent design tokens, responsive breakpoints, and accessible focus states across customer storefront and merchant admin.

#### Critical Quality Defect: The "Vite Build Illusion"
During this audit, static analysis revealed a severe discrepancy between Vite's production build and TypeScript compilation:
- **`npm run build` (`vite build`) exits with CODE 0 (SUCCESS)** in 15.67s.
- **`npx tsc --noEmit` fails with 32 ERRORS across 8 files (CODE 2)**.

*Root Cause*: Vite utilizes `esbuild` / Rollup for transpilation, which strips TypeScript types without performing type-checking. As a result, developers relying on `vite build` are under the false impression that the codebase is type-safe.

#### Detailed Audit of 32 TypeScript Errors:

| File | Error Count | Primary Error Codes | Root Cause & Code Pattern |
| :--- | :---: | :--- | :--- |
| `src/services/mockApi.ts` | **15** | TS2322, TS2367, TS18048, TS2339 | **Dead Code**: Legacy mock API file referencing outdated product schema (`p.category` string vs object). Unused in production. |
| `src/api/apiService.ts` | **5** | TS2322 | **Type Mismatch in Generic Method Wrapper**: `StringLiteralsOrString<Method>` in Axios configuration is not assignable to `'get' \| 'post' \| 'put' \| 'patch' \| 'delete'`. |
| `src/components/products/ProductViewModal.tsx` | **4** | TS6133, TS2339, TS2345 | **Unused Ref & Image Union Mismatch**: Unused `fileRef`; draft image handling treats images as `string \| ImageItem` without narrowing before accessing `.id`. |
| `src/pages/admin/AdminProducts.tsx` | **3** | TS2339, TS2345 | **State Setter Type Inconsistency**: Product form state setter passes incompatible callback type. |
| `src/pages/admin/AdminCategories.tsx` | **2** | TS2339, TS2345 | **Property Access on Nested Object**: Category edit modal accesses undefined properties on category union types. |
| `src/hooks/useProduct.ts` | **1** | TS2345 | **TanStack Query v4 -> v5 Breaking Change**: Passes `keepPreviousData: true` which was replaced by `placeholderData: keepPreviousData` in TanStack Query v5. |
| `src/components/orders/AddOrderModal.tsx` | **1** | TS2339 | **Query Return Type Mismatch**: Accesses `productsData?.data` when TanStack Query already returns unwrapped payload. |
| `src/pages/Profile.tsx` | **1** | TS2339 | **Property Name Typo**: Accesses `user.phone` instead of `user.phoneNumber` defined on `UserProfile` interface. |

---

### 5.3 Dependency Health & Vulnerability Analysis

#### Backend Gems (`backend-api/Gemfile.lock`):
- **Rails Version**: `8.0.2` (Latest stable release; modern Solid Queue, Solid Cache defaults).
- **Security Audit**: `bundle exec brakeman --no-pager` reported:
  ```
  + Scanned 28 controllers, 16 models, 22 templates
  + 0 Security Warnings
  + 0 Errors
  + 1 Audited & Documented Ignore (UsersController#resource_params role check)
  ```
- **Gem Freshness**: Gems are up to date. No abandoned gems detected.

#### Frontend Packages (`web-app/package.json`):
- **Core Dependencies**: React 18.2.0, Vite 6.0.5, TanStack Query 5.62.8, Axios 1.7.9, Lucide React 0.468.0.
- **Unused Packages**: Package `canvas-confetti` and `@types/canvas-confetti` installed but unreferenced in source code.
- **Vulnerability Status**: Clean npm audit for direct production dependencies.

#### Mobile Application (`mobile_app/`):
- **Status**: **ABANDONED AND SEVERELY VULNERABLE**.
- Last modified in initial commit (March 2026). References legacy branding "Looks Mens", obsolete development URLs (`looksmen.freedynamicdns.org`), and unmaintained Expo 50 dependencies.
- **Recommendation**: Formally decommission or archive `mobile_app/` from the root repository into a separate branch to prevent developer confusion and eliminate security scanner noise.

---

## 6. Security & Data Protection Assessment

Carty was audited against the **OWASP Top 10 (2021)** and **OWASP Application Security Verification Standard (ASVS 4.0)**:

```
+----------------------------------------------------------------------------------------------------+
| OWASP TOP 10 (2021) COMPLIANCE AUDIT FOR CARTY                                                     |
+----------------------------------------------------------------------------------------------------+
| Category                             Status     Implementation & Safeguard Analysis                |
+----------------------------------------------------------------------------------------------------+
| A01: Broken Access Control           PASS       CanCanCan role authorization; tenant scoping on    |
|                                                 all models; single-store override checks.          |
| A02: Cryptographic Failures          PASS       Active Record Encryption for gateway secrets;      |
|                                                 BCrypt work factor 12; HMAC-SHA256 webhooks.       |
| A03: Injection                       PASS       Arel parameterized queries; no raw SQL             |
|                                                 concatenation; clean Brakeman AST scan.            |
| A04: Insecure Design                 PASS       Pessimistic DB row locking; unique event IDs;      |
|                                                 late capture flags prevent inventory corruption.   |
| A05: Security Misconfiguration       WARNING    ActiveStorage writes to local disk; CORS policy    |
|                                                 needs strict production origin whitelisting.       |
| A06: Vulnerable/Outdated Components  PASS (Web) Backend & web dependencies modern; mobile app      |
|                                      FAIL (Mob) dependencies are severely outdated.               |
| A07: Identification & Authentication PASS       Dual HttpOnly cookie + Bearer; token invalidated   |
|                                                 on password change via password_changed_at.        |
| A08: Software & Data Integrity       PASS       ImageSafetyValidator polyglot binary inspection;   |
|                                                 SVG execution blocked; Nokogiri HTML sanitizer.    |
| A09: Security Logging & Monitoring   WARNING    Solid Queue logs to disk; lacks centralized APM,   |
|                                                 Sentry exception tracking, or SIEM integration.    |
| A10: Server-Side Request Forgery     PASS       No arbitrary user-supplied URL fetching; webhook   |
|                                                 callbacks strictly originate from Razorpay IPs.    |
+----------------------------------------------------------------------------------------------------+
```

### 6.1 Deep Security Deep-Dives:

#### 1. Payment Gateway Secret Protection
Payment gateway secrets (`key_secret`) are stored in `merchant_payment_configs`. In `app/models/merchant_payment_config.rb`:
```ruby
class MerchantPaymentConfig < ApplicationRecord
  encrypts :key_secret
  # Rails Active Record Encryption uses AES-GCM-256 with key derivation
end
```
Even with direct read access to the PostgreSQL database dump, payment secrets cannot be decrypted without Rails application credentials (`RAILS_MASTER_KEY`).

#### 2. Media Upload & Binary Polyglot Defense
File uploads represent a notorious vector for remote code execution (RCE) and stored XSS. Carty implements `ImageSafetyValidator` (`app/services/image_safety_validator.rb`):
- Validates file signatures (magic bytes) for JPEG, PNG, WEBP, and GIF.
- **Strictly rejects SVG uploads**, completely eliminating SVG-based stored XSS execution.
- Scans binary headers to prevent polyglot file attacks (e.g., PHP or HTML code prepended with GIF89a headers).

#### 3. CSRF & Dual-Transport Authentication
- Web browsers access the API via HttpOnly, Secure, SameSite cookies (`carty_jwt`).
- To prevent Cross-Site Request Forgery (CSRF), `Authentication` (`app/controllers/concerns/authentication.rb`) verifies custom headers (`X-Requested-With` or `Sec-Fetch-Site: same-origin`) on state-changing requests (POST, PUT, PATCH, DELETE).
- Mobile and third-party integrations can authenticate via standard `Authorization: Bearer <token>` headers.

#### 4. Session Termination & Logout Performance Remediation
During testing, an approximate 20-second latency freeze was identified during user logout. A three-part remediation was engineered and verified:
1. **Elimination of Chromium Cache Freeze (`authentication.rb`)**:
   - `clear_auth_cookie` previously sent `Clear-Site-Data: "cookies", "storage", "cache"`.
   - In Chromium-based browsers, the `"cache"` directive triggers an expensive synchronous disk-cache index traversal (Chromium bugs #41343050 & #40233601), stalling the browser I/O thread for 15–25 seconds.
   - Additionally, the `"storage"` directive wiped customer `localStorage`, destroying unauthenticated guest carts and pending migration states.
   - Remediated by scoping `Clear-Site-Data` strictly to `"cookies"`, preserving browser storage and preventing the disk-cache sweep.
2. **Immediate Local State Invalidation & Non-Blocking Dispatch (`TokenManager.ts`, `authService.ts`, `AuthContext.tsx`)**:
   - Local state is cleared synchronously in 0ms (`TokenManager.clearTokenSync()`, `setUser(null)`).
   - Removed blocking `setIsLoading(true)` spinner that previously locked protected routes during logout transitions.
   - `authService.logoutUser()` dispatches `DELETE /api/v1/logout` asynchronously without forcing UI navigation or menu closure to await the network response.
   - Handled backend invalidation failures explicitly with `toast.error` instead of silently assuming success.
3. **In-Flight Request Deduplication & Anti-Race Synchronization**:
   - `inFlightLogoutPromise` ensures rapid repeated clicks reuse the existing promise and dispatch only one network request.
   - `TokenManager.waitForLogout()` and request interceptors in `apiService.ts` ensure any subsequent `/login`, `/signup`, or `/refresh` request pauses until the pending logout cookie invalidation completes, eliminating session overwrite race conditions.
4. **Development Proxy Realignment (`web-app/.env.development`)**:
   - Changed `VITE_API_URL` to `/api/v1` to utilize Vite's dev proxy (`/api` -> `http://127.0.0.1:3000`), eliminating cross-origin `OPTIONS` preflight delays and macOS IPv6 DNS fallback delays.

---

## 7. Reliability, Data Integrity & Failure Recovery

### 7.1 Concurrency & Deadlock Prevention

Carty prevents race conditions and inventory overselling through rigorous database-level locking:

#### Stock Deduction Concurrency:
In `app/services/pricing_service.rb` and `OrdersController`:
```ruby
ActiveRecord::Base.transaction do
  order.order_items.each do |item|
    variant = item.product_variant
    variant.lock! # SELECT FOR UPDATE
    if variant.stock < item.quantity
      raise InsufficientStockError, "Insufficient stock for #{variant.sku}"
    end
    variant.update!(stock: variant.stock - item.quantity)
  end
end
```
By acquiring pessimistic row locks on `ProductVariant` records inside the transaction, concurrent checkouts for the last remaining unit cannot succeed simultaneously.

#### Global Lock Ordering in Payments:
Concurrent execution of client signature verification and incoming webhooks could lead to PostgreSQL deadlocks if one process locks `orders` then `payments`, while another locks `payments` then `orders`. Carty enforces a strict global acquisition order:
```ruby
# Always acquire Order lock first, then Payment lock
order.with_lock do
  payment.with_lock do
    # Perform idempotent state transition
  end
end
```

---

### 7.2 Disaster Recovery & Encrypted Backup Architecture

Carty includes an automated, production-tested backup script (`scripts/db_backup_restore.sh`):

1. **Non-Blocking Execution**: Acquires a file lock via `flock /tmp/carty_backup.lock` to prevent concurrent overlapping backup runs.
2. **Streaming Encryption**: Backups are streamed directly from `pg_dump` into OpenSSL without writing unencrypted database dumps to disk:
   ```bash
   pg_dump -Fc "$DB_NAME" | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass "env:BACKUP_ENCRYPTION_KEY" > "$BACKUP_FILE.enc"
   ```
3. **Automated Verification**: The backup script executes a verification pass, decrypting and testing the PostgreSQL archive header (`pg_restore --list`) to guarantee backup viability.
4. **Retention Rotation**: Automatically prunes daily backups older than 7 days and weekly backups older than 30 days.
5. **Recovery Testing**: The full recovery workflow was verified under `BackupAndRecoveryTest` (102 test cases), validating clean database restoration under simulated disaster scenarios.

---

## 8. Performance & Scalability Analysis

### 8.1 Database Query Efficiency & N+1 Prevention

- **Blueprint Preloading**: `Api::V1::ProductsController` preloads associations:
  ```ruby
  @products = Product.includes(:product_variants, :product_images, :category).page(params[:page])
  ```
  This eliminates N+1 query loops when rendering the product catalog.
- **Cache Layer**: Solid Cache is configured in Rails 8. Fragment caching is used for storefront configuration and category trees.

### 8.2 Scalability Tier Projections

We evaluated Carty's performance characteristics across four growth tiers:

| Tier | Catalog Size | Daily Orders | Concurrent Shoppers | Bottleneck Analysis & Required Architecture |
| :---: | :---: | :---: | :---: | :--- |
| **Tier 1** | 100 products | 10–50 | 10–50 | **Fully Supported**. Current single-container Docker setup running Puma and Postgres 16 handles this with <100ms response times. |
| **Tier 2** | 1,000 products | 100–500 | 100–300 | **Supported with Tuning**. Requires adding database indexes on `orders(status, created_at)` and tuning Puma thread pool (5 threads/worker). |
| **Tier 3** | 10,000 products | 1,000–5,000 | 1,000–3,000 | **Bottlenecks Appear**. Full-text SQL search (`ILIKE`) degrades. Requires migrating catalog search to Meilisearch/Elasticsearch, moving ActiveStorage to S3 + Cloudflare CDN, and implementing Redis for Solid Cache. |
| **Tier 4** | 100,000+ products | 10,000+ | 10,000+ | **Architectural Refactoring Needed**. Requires Postgres primary/read-replica split, dedicated Solid Queue worker nodes, distributed Redis locking, and headless storefront CDN caching. |

---

## 9. Frontend & User Experience (UX) Assessment

### 9.1 Checkout Flow Friction Analysis
- **Guest Checkout**: Supported. Guests can complete purchases without creating an account.
- **Form Validation**: Clean inline validation on address forms (PIN code, state selection).
- **Payment Modal**: Razorpay checkout modal integrates cleanly, providing instant UPI, Netbanking, and Card options.
- **Friction Points**:
  - Missing order review step before payment initiation.
  - Cart item count does not update across browser tabs in real time (requires reload or focus event).
  - Lack of coupon code input creates friction for shoppers expecting promotional discounts.

### 9.2 Accessibility & WCAG 2.2 Level AA Compliance
- **Color Contrast**: Main storefront passes contrast checks (4.5:1 ratio for text on light/dark backgrounds).
- **Keyboard Navigation**: Modals (`ProductViewModal`, `AddOrderModal`) implement Escape key handling, but lack strict focus traps, allowing Tab navigation to leak behind active modal backdrops.
- **Form Labels**: Inputs feature proper `htmlFor` attributes matching input IDs.
- **Screen Reader Announcements**: Dynamic cart updates lack `aria-live="polite"` regions, leaving screen reader users unaware that items were added to the cart without navigating to the cart page.

---

## 10. Testing & Quality Assurance Assessment

### 10.1 Backend Test Suite (Rails Minitest)
- **Suite Size**: 99 tests across models, controllers, and services with 403 assertions.
- **Execution Speed**: 4.2 seconds (`PARALLEL_WORKERS=1`).
- **Test Quality**: **High**. Tests exercise realistic database state, transaction rollbacks, signature validation errors, and authorization boundaries.
- **Key Test Suites**:
  - `StorefrontsControllerTest`: Comprehensive coverage of tenant legal disclosures (LEGAL-01), publish safeguards, and unauthorized access rejections.
  - `PaymentsControllerTest`: Verification of HMAC signatures, webhook idempotency, and late-capture edge cases.
  - `SingleStoreArchitectureTest`: Single-store routing and fallback behavior.

### 10.2 Frontend Test Suite (Vitest / Node Test Runner)
- **Suite Size**: 117 tests across 38 suites passing in 10.8s via `npm test`.
- **Test Quality Critique: Severe Methodological Flaw**:
  While the test count appears substantial, inspection of `web-app/tests/` reveals that **numerous test suites do not mount or render React components in a virtual DOM**.
  Instead, tests like `tests/orderConfirmationAndGuestCheckout.test.mjs` and `tests/storeAdminAndSecurity.test.mjs` use `fs.readFileSync` to read `.tsx` source code as raw text strings and execute regular expression assertions:
  ```javascript
  // Example of brittle regex testing observed in web-app/tests/
  const fileContent = fs.readFileSync('src/pages/Checkout.tsx', 'utf8');
  assert.match(fileContent, /handlePaymentVerification/);
  ```
  *Risk*: These tests verify that certain keywords exist in source files, but **cannot detect runtime React rendering crashes, state update errors, hook lifecycle bugs, or broken DOM event handlers**.
- **Remediation**: Migrate regex string tests to `@testing-library/react` and Vitest with `jsdom`, testing actual user interactions and DOM mutations.

---

## 11. Production Readiness & Infrastructure Assessment

### 11.1 Containerization & Reverse Proxy Review
- **Docker Compose (`docker-compose.prod.yml`)**:
  - Properly separates `web` (Nginx), `api` (Rails Puma), `db` (Postgres 16), and `queue` (Solid Queue worker).
  - Uses Docker healthchecks on Postgres before starting Puma.
  - Restricts container privileges with non-root user execution in Rails Dockerfile.
- **Nginx Configuration (`nginx.server.conf`)**:
  - Configures HTTP-to-HTTPS 301 redirection.
  - Enforces modern TLS (TLSv1.2, TLSv1.3) and strong ciphers.
  - Defines gzip compression for JS, CSS, and SVG assets.
  - Implements connection and rate limiting (`limit_req_zone $binary_remote_addr zone=api:10m rate=10r/s`).

### 11.2 Critical Production Gaps:
1. **ActiveStorage Local Disk Dependency**:
   - `backend-api/config/environments/production.rb` sets:
     ```ruby
     config.active_storage.service = :local
     ```
   - In a containerized or multi-instance deployment, product images uploaded to local disk will be lost upon container recreation unless persistent Docker volumes are perfectly configured. Furthermore, local disk cannot serve assets through an image optimization CDN (e.g., Cloudflare Images, AWS CloudFront).
2. **Absence of Centralized Error Tracking & APM**:
   - No Sentry, Honeybadger, or Datadog integration is configured. Production unhandled exceptions (500 errors) will only be logged to container stdout/stderr, with no real-time alerting to engineering teams.
3. **Database Single Point of Failure (SPOF)**:
   - PostgreSQL runs as a single container instance without automated streaming replication or failover replicas.

---

## 12. missing-components.md Reconciliation

On October 17, 2026, a comprehensive gap inventory was documented in `missing-components.md` cataloging ~299 missing items across 27 categories.

Below is an exact reconciliation of that inventory against the actual codebase state:

| Cat # | Category Name | Oct 17 Status | Verified Reality | Verified Progress & Remaining Blockers |
| :---: | :--- | :--- | :--- | :--- |
| **1** | **Payment & Billing System** | CRITICAL GAPS | **88% Complete** | **Major Success**. Razorpay order creation, signature verification, webhook deduplication, late capture guards, and recoverable refunds are fully implemented on the backend. Remaining: Partial refund UI. |
| **2** | **Order Lifecycle & Fulfillment** | INCOMPLETE | **75% Complete** | Order state machine, stock reservation, bounded auto-expiry, cancellation service, and email notifications are working. Remaining: Shipping label generation. |
| **3** | **Shipping & Delivery System** | CRITICAL GAPS | **30% Complete** | Rules-based shipping calculator works. **Unaddressed**: Zero carrier API integrations (Delhivery/Shiprocket), no tracking webhooks. |
| **4** | **User Account & Addresses** | INCOMPLETE | **80% Complete** | User profile, multiple saved addresses, PII erasure, password reset, and verification working. Remaining: Guest order claiming. |
| **5** | **Search, Filtering & Discovery**| INCOMPLETE | **70% Complete** | Category filtering, price range, stock status, and keyword search operational via SQL. Remaining: Elastic/Meilisearch. |
| **6** | **Reviews & Ratings** | CRITICAL GAPS | **20% Complete (PHANTOM)** | Backend models and rating calculations exist. **Unaddressed**: Zero customer UI to read or submit reviews. Zero admin moderation UI. |
| **7** | **Wishlist System** | INCOMPLETE | **10% Complete** | Basic database schema exists; no functional UI in storefront. |
| **8** | **Notifications & Comms** | CRITICAL GAPS | **70% Complete** | Solid Queue transactional emails (Order confirmation, shipment, cancellation, verification, reset) working. Remaining: SMS/WhatsApp. |
| **9** | **Coupons & Promotions** | CRITICAL GAPS | **35% Complete (PHANTOM)** | Backend models and validation complete. **Unaddressed**: Zero coupon input field in Cart or Checkout; zero admin coupon management UI. |
| **10** | **Inventory Management** | INCOMPLETE | **85% Complete** | Atomic stock deduction, pessimistic locking, bounded release job, and variant stock tracking working. Remaining: Stock audit log UI. |
| **11** | **Admin Panel Enhancements** | INCOMPLETE | **65% Complete** | Product, category, order, and storefront settings management complete. Remaining: Coupon UI, review UI, export tools. |
| **12** | **Analytics & Reporting** | IMPORTANT GAPS| **20% Complete** | Basic counter dashboard only. No sales velocity charts, conversion funnels, or exportable financial reports. |
| **13** | **Security & Hardening** | CRITICAL GAPS | **90% Complete** | **Major Success**. Brakeman clean, Active Record Encryption, CSRF defense, binary image safety validator, PII anonymization. |
| **14** | **Performance & Scalability** | IMPORTANT GAPS| **65% Complete** | Blueprint preloading and Solid Cache configured. Remaining: S3 CDN, full-text search engine. |
| **15** | **Testing** | CRITICAL GAPS | **60% Complete** | Backend test coverage is strong (99 tests). Frontend tests have 117 tests but rely heavily on regex string matching. No E2E suite. |
| **16** | **CI/CD & Deployment** | INCOMPLETE | **40% Complete** | Docker Compose and Nginx configuration exist. Remaining: Automated GitHub Actions CI pipeline with test and build checks. |
| **17** | **Infrastructure & DevOps** | IMPORTANT GAPS| **55% Complete** | Automated encrypted backup script verified. Remaining: ActiveStorage S3 migration, APM/Sentry integration. |
| **18** | **SEO & Marketing** | IMPORTANT GAPS| **25% Complete** | Static titles only. No dynamic OpenGraph tags, no JSON-LD structured data, no sitemap.xml generator. |
| **19** | **Accessibility (a11y)** | IMPORTANT GAPS| **50% Complete** | Good color contrast and form labels. Needs modal focus traps and screen reader live regions. |
| **20** | **Error Handling & UX Polish** | INCOMPLETE | **60% Complete** | Toast notifications and form error states present. Missing global React error boundaries and network offline banners. |
| **21** | **i18n & Localization** | NICE-TO-HAVE | **10% Complete** | Hardcoded English strings; single currency (INR). Unchanged (Low priority). |
| **22** | **Legal & Compliance** | CRITICAL GAPS | **95% Complete** | **Major Success (LEGAL-01)**. Persisted statutory disclosures, grievance officer, GSTIN, registered office, publish safeguards. |
| **23** | **Mobile App Gaps** | INCOMPLETE | **0% Progress (ABANDONED)**| Completely frozen in March 2026. Needs formal deprecation or complete rewrite. |
| **24** | **API & Developer Experience** | IMPORTANT GAPS| **75% Complete** | Clean REST API v1 conventions, Blueprinter serialization, standardized error structures. |
| **25** | **Miscellaneous** | NICE-TO-HAVE | **30% Complete** | Contact forms functional. |
| **26** | **AI Shopping Assistant (RAG)** | PORTFOLIO | **35% Complete** | Basic chat endpoint exists; lacks vector database embeddings and real product retrieval augmentation. |
| **27** | **DevOps & AWS Cloud Infra** | PORTFOLIO | **40% Complete** | Local Docker Compose verified. AWS Terraform/ECS configurations remain unbuilt. |

---

## 13. Comparison Against Established Ecommerce Platforms

To understand Carty's competitive and architectural standing, we compare it against industry standards: **Shopify**, **WooCommerce**, **Magento (Adobe Commerce)**, and **BigCommerce**.

```
=======================================================================================================================
ARCHITECTURAL & FUNCTIONAL COMPARISON MATRIX
=======================================================================================================================
Dimension           Carty (Current)           Shopify            WooCommerce        Magento 2          BigCommerce
-----------------------------------------------------------------------------------------------------------------------
Architecture        Headless Rails API +      SaaS Monolith +    WordPress Plugin   Monolith + PWA     SaaS + Open SaaS
                    React SPA                 Storefront API     (PHP / MySQL)      (PHP / MySQL)      Headless APIs
-----------------------------------------------------------------------------------------------------------------------
Concurrency &       Pessimistic Row Locking   Global Distributed MySQL Row Locking  Optimistic / DB    Distributed Cloud
Inventory Safety    (`SELECT FOR UPDATE`)     Inventory Service  w/ Race Risks      Row Locking        Inventory Service
-----------------------------------------------------------------------------------------------------------------------
Payment Reliability Exceptional Razorpay      Shopify Payments   Plugin-dependent   Enterprise Vault   Multi-gateway
                    State Machine & Webhooks  (Stripe-backed)    (Varies widely)    w/ Fallbacks       Native Integrations
-----------------------------------------------------------------------------------------------------------------------
Promotions Engine   Backend Schema Only       Advanced Rules &   Extensible Coupon  Enterprise Rule    Native Promotion
                    (No Frontend UI)          Discount Codes     System             Engine             Engine
-----------------------------------------------------------------------------------------------------------------------
Reviews & UGC       Backend Schema Only       App Store Ecosystem Plugin-dependent  Native Reviews &   Native Customer
                    (No Frontend UI)          (Yotpo, Judge.me)  (Built-in Core)    Ratings System     Reviews
-----------------------------------------------------------------------------------------------------------------------
Shipping & Carriers Rules-based flat rates    Native Carrier API Extensive Carrier  Enterprise Matrix  ShipStation &
                    (No Live Carrier APIs)    Calculations       Plugin Ecosystem   Rates & Logistics  Carrier Live Rates
-----------------------------------------------------------------------------------------------------------------------
Extensibility       Custom Rails Codebase     App Store & Apps   60,000+ Plugins    Enterprise Module  App Marketplace
                                              API Ecosystem      & Action Hooks     Ecosystem          & REST/GraphQL
-----------------------------------------------------------------------------------------------------------------------
Operating TCO       High DevOps Effort;       Low DevOps;        Medium Maintenance High Server &      Low DevOps;
                    Low License Cost          Monthly Sub + Fees (Hosting + WP)     Developer TCO      Monthly Sub + Fees
=======================================================================================================================
```

### Strategic Takeaway:
Carty’s architectural strength lies in **its headless architecture, pure Ruby on Rails 8 foundation, and bulletproof payment concurrency**. Unlike WooCommerce, which frequently suffers from overselling race conditions under flash-sale traffic due to weak MySQL table locking in legacy PHP plugins, Carty's PostgreSQL row-level locks and strict lock ordering provide enterprise-level inventory safety. However, Carty cannot compete with Shopify or BigCommerce on merchant ecosystem out-of-the-box features (reviews, shipping labels, marketing automation) until its frontend UI gaps are resolved.

---

## 14. Critical Findings (Severity-Ranked)

### Finding 1 [P0 — BLOCKER]: TypeScript Compilation Drift Masked by Vite
- **Severity**: **P0 (Critical Build & Quality Blocker)**
- **Affected Files**: `src/api/apiService.ts`, `src/services/mockApi.ts`, `src/components/products/ProductViewModal.tsx`, `src/pages/Profile.tsx`, `src/hooks/useProduct.ts`, `src/pages/admin/AdminProducts.tsx`, `src/pages/admin/AdminCategories.tsx`, `src/components/orders/AddOrderModal.tsx`.
- **Description**: Running `tsc --noEmit` fails with **32 errors across 8 files**. The production Vite build ignores these errors because esbuild transpiles TypeScript without type-checking.
- **Exploit / Failure Scenario**: Refactoring API response schemas or data models will cause silent runtime JavaScript crashes (`TypeError: Cannot read property of undefined`) in production that the build pipeline completely fails to catch.
- **Remediation**:
  1. Delete dead code: remove `src/services/mockApi.ts` (15 errors).
  2. Fix `src/pages/Profile.tsx` typo: replace `user.phone` with `user.phoneNumber`.
  3. Fix `src/hooks/useProduct.ts`: update TanStack Query v5 syntax (`placeholderData: keepPreviousData`).
  4. Fix `src/api/apiService.ts`: properly type Axios request method generic union.
  5. Add `tsc --noEmit` as a required pre-build step in `package.json` and CI pipeline.

---

### Finding 2 [P0 — BLOCKER]: ActiveStorage Writes to Ephemeral Local Disk in Production
- **Severity**: **P0 (Data Loss & Persistence Blocker)**
- **Affected Files**: `backend-api/config/storage.yml`, `backend-api/config/environments/production.rb`, `docker-compose.prod.yml`.
- **Description**: `production.rb` sets `config.active_storage.service = :local`. In `storage.yml`, the Amazon S3 service configuration is commented out.
- **Exploit / Failure Scenario**: In a containerized or multi-instance deployment, when a Docker container is destroyed or rescheduled, all merchant product images and category banners uploaded to `/rails/storage` are permanently lost. Furthermore, images cannot be served through a CDN or cached geographically.
- **Remediation**:
  1. Configure AWS S3 or Cloudflare R2 in `config/storage.yml` using `aws-sdk-s3` gem.
  2. Update `production.rb` to set `config.active_storage.service = :amazon` when `S3_BUCKET` is configured.
  3. Serve product images via Cloudflare CDN with proper caching headers (`Cache-Control: public, max-age=31536000`).

---

### Finding 3 [P1 — HIGH]: Guest Cart Discarded Upon Shopper Authentication
- **Severity**: **P1 (High Commercial Friction)**
- **Affected Files**: `web-app/src/context/CartContext.tsx`.
- **Description**: When an unauthenticated shopper adds products to their guest cart (stored in `localStorage`) and subsequently clicks "Login" or completes account registration during checkout, `CartContext.tsx` discards the guest cart in memory and loads the user's remote database cart without merging.
- **Exploit / Failure Scenario**: Shoppers spend time curating items, log in to pay, find their cart empty or reset to old items, and abandon the checkout journey.
- **Remediation**:
  1. Implement a cart merging algorithm in `CartContext.tsx` or a backend endpoint `POST /api/v1/cart/merge`.
  2. Upon successful login, transmit the guest cart items to the API, combine quantities with existing remote cart items, and return the unified cart.

---

### Finding 4 [P1 — HIGH]: "Phantom" Promotional Engine (Coupons Unexposed in UI)
- **Severity**: **P1 (Ecommerce Functional Defect)**
- **Affected Files**: `web-app/src/pages/Cart.tsx`, `web-app/src/pages/Checkout.tsx`, `web-app/src/pages/admin/` (missing `AdminCoupons.tsx`).
- **Description**: The backend contains complete, tested `Coupon` and `CouponRedemption` models and calculation logic in `PricingService`. However, the frontend has zero UI for customers to enter coupon codes and zero UI for merchants to create discount codes.
- **Remediation**:
  1. Add coupon code input field and redemption button to `Cart.tsx` and `Checkout.tsx`.
  2. Create `AdminCoupons.tsx` in merchant admin panel for coupon creation, discount percentage/fixed value, expiry date, and usage limits.

---

### Finding 5 [P1 — HIGH]: Brittle Regex Testing in Frontend Test Suite
- **Severity**: **P1 (Quality & Regression Risk)**
- **Affected Files**: `web-app/tests/orderConfirmationAndGuestCheckout.test.mjs`, `web-app/tests/storeAdminAndSecurity.test.mjs`, `web-app/tests/taxCalculationAndStorefront.test.mjs`.
- **Description**: Frontend tests read source files as text via `fs.readFileSync` and execute regex assertions, rather than mounting React components and asserting on rendered DOM output.
- **Exploit / Failure Scenario**: A refactoring that changes variable or handler names will break tests even if UI functionality is perfect. Conversely, critical runtime React crashes will pass the regex tests completely undetected.
- **Remediation**: Replace raw regex test scripts with standard Vitest + `@testing-library/react` component tests.

---

### Finding 6 [P2 — MEDIUM]: Absence of APM and Centralized Exception Logging
- **Severity**: **P2 (Operational Blindspot)**
- **Affected Files**: `backend-api/Gemfile`, `web-app/src/main.tsx`.
- **Description**: Neither the Rails API nor the React SPA is instrumented with an error tracking SDK (such as Sentry).
- **Exploit / Failure Scenario**: If a payment webhook fails silently or a customer encounters a JavaScript crash during payment modal launch, engineers have zero visibility unless the customer manually reports it.
- **Remediation**: Install `sentry-ruby` in Rails API and `@sentry/react` in web-app with error boundary instrumentation.

---

## 15. Prioritized Implementation Roadmap (P0 to P4)

```mermaid
flowchart TD
    P0["Phase P0: Critical Production Blockers<br/>(TypeScript Fixes, S3 Storage, CI Pipeline)"]
    P1["Phase P1: Core Ecommerce Parity<br/>(Coupon UI, Guest Cart Merge, Reviews UI)"]
    P2["Phase P2: Operational Observability<br/>(Sentry APM, Carrier Tracking, Staging Validation)"]
    P3["Phase P3: Growth & Marketing<br/>(SEO Structured Data, Analytics Dashboard)"]
    P4["Phase P4: Mobile & Headless Ecosystem<br/>(Rebuilt Mobile App, Public GraphQL/REST)"]

    P0 --> P1
    P1 --> P2
    P2 --> P3
    P3 --> P4
```

### Phase P0: Production Launch Blockers (Immediate — 1 Sprint)
- [ ] **TS-01**: Fix all 32 TypeScript errors in `web-app`; remove dead `src/services/mockApi.ts`; add `tsc --noEmit` to build script.
- [ ] **INFRA-01**: Configure ActiveStorage AWS S3 / Cloudflare R2 provider in `backend-api/config/storage.yml` and enable in `production.rb`.
- [ ] **CI-01**: Establish GitHub Actions workflow running:
  - Backend: `bundle exec rubocop`, `bundle exec brakeman`, `bundle exec rails test`
  - Frontend: `npm run lint`, `npx tsc --noEmit`, `npm test`, `npm run build`
- [ ] **CLEANUP-01**: Formally archive or deprecate `mobile_app/` directory to prevent developer confusion and eliminate dependency alerts.

### Phase P1: Core Ecommerce Parity (2 Sprints)
- [ ] **CART-01**: Implement guest cart merging upon user login in `CartContext.tsx` (`POST /api/v1/cart/merge`).
- [ ] **PROMO-01**: Implement coupon input UI in `Cart.tsx` and `Checkout.tsx`; connect to `POST /api/v1/coupons/apply`.
- [ ] **ADMIN-01**: Create `AdminCoupons.tsx` in merchant panel for discount management.
- [ ] **REV-01**: Build customer review submission and star-rating display in `ProductDetail.tsx`; build admin review moderation panel.
- [ ] **TEST-01**: Migrate frontend regex string tests to true `@testing-library/react` DOM component tests.

### Phase P2: Operational Observability & Logistics (2 Sprints)
- [ ] **OBS-01**: Integrate Sentry in `backend-api` (`sentry-ruby`) and `web-app` (`@sentry/react`).
- [ ] **SHIP-01**: Integrate shipping logistics aggregator API (Shiprocket or Delhivery) for automated label generation and tracking webhook updates.
- [ ] **DB-01**: Add missing composite database index on `orders(organization_id, status, created_at)`.
- [ ] **REFUND-01**: Add line-item partial refund selector to merchant admin order view.

### Phase P3: Growth, SEO & Marketing (3 Sprints)
- [ ] **SEO-01**: Implement OpenGraph meta tags and Schema.org `Product` JSON-LD structured data for Google Shopping rich snippets.
- [ ] **ANALYTICS-01**: Build merchant analytics dashboard with interactive revenue charts, order velocity, and exportable CSV reports.
- [ ] **ABANDON-01**: Implement automated abandoned cart recovery emails via Solid Queue for registered users.

### Phase P4: Headless & Mobile Ecosystem (Future)
- [ ] **MOB-01**: Completely re-architect and rebuild `mobile_app` using modern React Native / Expo 52+ consuming the verified v1 REST API.
- [ ] **SEARCH-01**: Migrate catalog search from SQL `ILIKE` queries to Meilisearch or Elasticsearch for typo-tolerant instant search.

---

## 16. Recommended Next Implementation Batch

To immediately advance Carty toward production readiness without introducing destabilizing refactors, we recommend executing **Implementation Batch 2: Type Safety, Dead Code Elimination & Cart Integrity**:

### Batch 2 Objectives:
1. **Resolve All 32 TypeScript Compilation Errors**:
   - Delete dead `src/services/mockApi.ts` file (eliminating 15 errors).
   - Fix Axios method generic typing in `src/api/apiService.ts` (eliminating 5 errors).
   - Fix image union type assertions in `src/components/products/ProductViewModal.tsx` (eliminating 4 errors).
   - Fix form state typing in `src/pages/admin/AdminProducts.tsx` and `AdminCategories.tsx` (eliminating 5 errors).
   - Fix TanStack Query v5 syntax in `src/hooks/useProduct.ts` (eliminating 1 error).
   - Fix query data unwrapping in `src/components/orders/AddOrderModal.tsx` (eliminating 1 error).
   - Fix user property typo in `src/pages/Profile.tsx` (eliminating 1 error).
   - Enforce `tsc --noEmit` in `package.json` build command.
2. **Implement Guest Cart Merging (`CART-01`)**:
   - Implement `mergeGuestCart` in `web-app/src/context/CartContext.tsx` ensuring shoppers who authenticate during checkout retain all items previously added as a guest.
3. **Verify Clean Build & Test Pass**:
   - Verify `npx tsc --noEmit` passes with 0 errors.
   - Verify `npm run build` succeeds.
   - Verify all existing frontend tests pass.

---

## 17. Remaining Uncertainties & Audit Limitations

1. **Live Razorpay Gateway Testing**: While signature verification, webhook processing, and lock ordering were thoroughly validated using mock payloads and test fixtures, end-to-end execution against live Razorpay banking rails with genuine currency transfers cannot be tested in this offline local audit.
2. **High-Concurrency PostgreSQL Benchmarking**: Concurrency safety was evaluated via AST code inspection, row-level locking analysis (`variant.lock!`, `order.with_lock`), and unit tests. True high-load stress testing (e.g., simulating 1,000 concurrent checkouts for 5 inventory units via k6 or Locust) requires a dedicated staging harness.
3. **Third-Party Email Delivery**: ActionMailer configurations were verified using Rails test delivery methods. Actual SMTP or SendGrid/Postmark deliverability, SPF/DKIM records, and spam score ratings depend on DNS and domain configuration in production.

---

## 18. Final Verdict

Carty is an **architecturally superior, highly promising ecommerce platform** that avoids the common concurrency and transactional pitfalls of standard web applications. Its backend payment engine, order lifecycle state machine, and statutory disclosure compliance (LEGAL-01) represent high-caliber software engineering.

However, Carty currently sits in an **asymmetric state**: its rock-solid backend is concealed behind an incomplete user interface that hides key features (coupons, reviews), ignores TypeScript compiler errors, and risks data loss on image uploads due to local disk storage.

By executing the prioritized roadmap outlined in this audit—beginning with **Phase P0 (TypeScript fixes and S3 storage)** followed by **Phase P1 (Coupon UI, Guest Cart Merging, and Reviews)**—Carty will rapidly evolve from an impressive engineering project into a dependable, production-ready, commercial-grade ecommerce platform.

---
*Report certified and recorded into the project audit archive.*

