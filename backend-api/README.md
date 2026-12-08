# Carty API

The Rails 8 API behind the Carty storefront and admin. Setup, local development, tests, CI and deployment are described in the [main README](../README.md); this page covers only what is specific to the API.

## Layout

| Path | What lives there |
|------|------------------|
| `app/controllers/api/v1/` | Public and signed-in endpoints; `admin/` holds the store team's. Swagger UI at `/api-docs` in development and test. |
| `app/models/` | Models, with status lifecycles on AASM (see `concerns/status_lifecycle.rb`) |
| `app/services/` | Pricing, GST, shipping, payments and refunds, order placement, reorder, product search, PDFs, sitemap, AI assistant |
| `app/queries/` | Query objects, for example `ProductSearchQuery` (listing filters, facets, sorts) |
| `app/jobs/` | Background jobs; the scheduled ones are listed in `config/recurring.yml` |
| `app/serializer/` | Blueprinter serializers |
| `app/mailers/` | Customer and staff email, sent through `Notifications` (one email per type and record) |
| `config/themes/` | Per-client theme files, applied with `bin/rails "store:apply_theme[name]"` |
| `lib/tasks/` | Rake tasks: `store:*` (setup, owner, theme, launch check), `search:reindex`, `storage:migrate`, `ai:*`, `razorpay:smoke`, `e2e:seed` |
| `script/` | Backup, restore and offsite scripts (see [DISASTER_RECOVERY_RUNBOOK.md](../DISASTER_RECOVERY_RUNBOOK.md)) |
| `test/` | Minitest suite |

## Commands

Run them in the `backend` container, from the repository root:

```bash
docker compose exec backend bin/rails test
docker compose exec backend bundle exec rubocop
docker compose exec backend bundle exec brakeman -q --ensure-ignore-notes
```

The backup and restore drill (`test/unit/backup_and_recovery_test.rb`) needs `POSTGRES_USER` and `POSTGRES_PASSWORD` in the environment; CI sets them.

## Configuration

Environment variables are listed, with comments, in [.env.example](.env.example). Throttles (Rack::Attack) read `RATE_LIMIT_*` variables; their defaults are in `config/initializers/rack_attack.rb`. In production the API refuses to boot without email delivery and the Active Record encryption keys, and `docker-compose.prod.yml` refuses to start without `DATABASE_PASSWORD`, `APP_HOST` and `TYPESENSE_API_KEY`.

Never run `bin/rails e2e:seed` against the development database: it is for the throwaway `ecommerce_e2e` database that `web-app/e2e/start-backend.sh` creates.
