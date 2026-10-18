# 🛒 Carty — Modern Full-Stack E-Commerce

A full-stack, production-ready e-commerce platform built with Rails 8, React (Vite), and PostgreSQL, fully containerized with Docker.

## 🚀 Tech Stack

- **Backend API**: Ruby on Rails 8.0 (API mode), Puma, Solid Queue, Solid Cache, CanCanCan, JWT
- **Frontend Web**: React 18, Vite, TypeScript, Tailwind CSS, TanStack Query, React Router
- **Database**: PostgreSQL 15 (with pgvector support roadmap)
- **Containerization**: Docker & Docker Compose (dedicated development and production configurations)
- **Testing**: Minitest (models, validations, API controllers)

---

## 📦 Project Structure

```text
.
├── backend-api/          # Rails 8 REST API backend
│   ├── app/              # Models, Controllers, Services, Blueprints
│   ├── config/           # Routes, CORS, database, environments
│   ├── Dockerfile.dev    # Development Dockerfile
│   ├── Dockerfile.prod   # Multi-stage Production Dockerfile
│   └── test/             # Backend unit and integration tests
├── web-app/              # React + Vite frontend storefront
│   ├── src/              # Components, Pages, Context, Services
│   ├── Dockerfile.dev    # Development container
│   └── Dockerfile.prod   # Production container (Nginx static build)
├── mobile_app/           # React Native / Expo mobile app
├── docker-compose.yml     # Local development compose stack
├── docker-compose.prod.yml# Production compose stack
├── nginx.server.conf     # Reverse proxy & SSL termination config
└── Makefile              # Convenient CLI developer shortcuts
```

---

## 🧑‍💻 Local Development Setup

### Prerequisites

- [Docker Desktop](https://www.docker.com/) (running)
- Git

### 1. Start the Development Stack

You can use the Makefile shortcut:

```bash
make dev-containers
```

Or run Docker Compose directly:

```bash
docker compose up --build
```

### 2. First-Time Database Setup

Once the containers are running:

```bash
docker compose exec backend rails db:prepare db:seed
```

This will:
- Create the development and test databases (`ecommerce_development`, `ecommerce_test`)
- Run all migrations
- Seed default categories, products with variants, default admin (`admin@cartyshop.store` / `password123`), and customer accounts

### 3. Accessing the Application

| Service | URL | Notes |
|---------|-----|-------|
| **Frontend Storefront** | [http://localhost:5173](http://localhost:5173) | Vite Hot Module Replacement (HMR) enabled |
| **Backend API** | [http://localhost:3000](http://localhost:3000) | Rails API server |
| **API Health Check** | [http://localhost:3000/up](http://localhost:3000/up) | Returns HTTP 200 when alive |
| **Swagger API Docs** | [http://localhost:3000/api-docs](http://localhost:3000/api-docs) | Interactive Swagger UI (dev/test) |
| **PostgreSQL Database** | `localhost:5434` | User: `postgres`, Password: `password` |

### 4. Running Tests

Run the full automated test suite inside the backend container:

```bash
docker compose exec backend rails test
```

### 5. Stopping the Containers

```bash
make stop-containers
# or
docker compose down
```

---

## 🏭 Production Setup

Production uses `docker-compose.prod.yml` with multi-stage image builds, precompiled frontend assets served via Nginx, and hardened Rails production settings.

### Required Production Environment Variables

Configure these in your production host environment or `.env` file before booting the stack:

```bash
# Core Rails & Database
RAILS_ENV=production
SECRET_KEY_BASE=<64+ character random hex secret>
DATABASE_USER=postgres
DATABASE_PASSWORD=<strong-production-db-password>
DATABASE_URL=postgresql://postgres:<strong-production-db-password>@db:5432/ecommerce_production
APP_HOST=cartyshop.store
ALLOWED_ORIGINS=https://cartyshop.store,https://www.cartyshop.store

# Authentication & Session Security (Minimum 32 bytes / 256 bits)
JWT_SECRET_KEY=<32+ byte secure random secret>

# Payments (Razorpay Live or Test Gateway)
RAZORPAY_KEY_ID=rzp_live_<key_id>
RAZORPAY_KEY_SECRET=<razorpay_key_secret>
RAZORPAY_WEBHOOK_SECRET=<razorpay_webhook_secret>

# Database Backup Encryption (AES-256-GCM 32-byte hex key)
BACKUP_ENCRYPTION_KEY=<64 hex characters (32 bytes)>

# Outbound Email Delivery (Optional: Resend or SMTP; falls back to :log if unset)
RESEND_API_KEY=<resend-api-key>
# Or SMTP:
# SMTP_ADDRESS=smtp.resend.com
# SMTP_PORT=587
# SMTP_USERNAME=resend
# SMTP_PASSWORD=<smtp-password>
```

Generate secure keys:
```bash
# Generate SECRET_KEY_BASE
docker compose exec backend rails secret

# Generate JWT_SECRET_KEY (or openssl rand -hex 32)
openssl rand -hex 32

# Generate BACKUP_ENCRYPTION_KEY
openssl rand -hex 32
```

### Production Deployment & Migration Steps

1. **SSL Certificates**: Place valid Let's Encrypt certificates at `/etc/letsencrypt/live/cartyshop.store/fullchain.pem` and `privkey.pem` on the host.
2. **Build and start containers**:
```bash
docker compose -f docker-compose.prod.yml up --build -d
```
3. **Run database migrations**:
```bash
docker compose -f docker-compose.prod.yml exec backend bin/rails db:migrate
```
4. **Verify application health**:
```bash
curl -f https://cartyshop.store/api/v1/health
```