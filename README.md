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

Configure these in your production environment or `.env.production`:

```bash
RAILS_ENV=production
SECRET_KEY_BASE=<generated-secret>
DATABASE_URL=postgresql://user:password@db:5432/ecommerce_production
APP_HOST=cartyshop.store
ALLOWED_ORIGINS=https://cartyshop.store
```

Generate a secure secret key:
```bash
docker compose exec backend rails secret
```

Build and run in production mode:
```bash
make prod-containers
# or
docker compose -f docker-compose.prod.yml up --build -d
```