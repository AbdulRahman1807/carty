# Carty API

The Rails 8 API behind the Carty storefront and admin. Setup, local development, tests, CI and deployment are described in the [main README](../README.md); this page covers only what is specific to the API.

## Layout

| Path | What lives there |
|------|------------------|
| `app/controllers/api/v1/` | Public and signed-in endpoints; `admin/` holds the store team's. Swagger UI at `/api-docs` in development and test. |
| `app/models/` | Models, with status lifecycles on AASM (see `concerns/status_lifecycle.rb`), and the plain Ruby objects that read a model's JSON settings (`StorefrontConfig`, `BusinessSettings`) |
| `app/validators/` | Validators shared by models: the two settings validators and `StorefrontLinkValidator` |
| `app/services/` | Pricing, GST, shipping, payments and refunds, order placement, reorder, product search, PDFs, sitemap, AI assistant |
| `app/queries/` | Query objects, for example `ProductSearchQuery` (listing filters, facets, sorts) |
| `app/jobs/` | Background jobs; the scheduled ones are listed in `config/recurring.yml` |
| `app/serializer/` | Blueprinter serializers |
| `app/mailers/` | Customer and staff email, sent through `Notifications` (one email per type and record) |
| `config/themes/` | Per-client theme files, applied with `bin/rails "store:apply_theme[name]"` |
| `lib/tasks/` | Rake tasks: `store:*` (setup, owner, theme, launch check), `search:reindex`, `storage:migrate`, `ai:*`, `razorpay:smoke`, `e2e:seed` |
| `script/` | Backup, restore and offsite scripts (see [DISASTER_RECOVERY_RUNBOOK.md](../DISASTER_RECOVERY_RUNBOOK.md)) |
| `test/` | Minitest suite |

## Responses

Every controller answers through `ResponseRenderingConcern` (included in `ApplicationController`), so every endpoint has the same envelope:

| Helper | Body |
|--------|------|
| `render_success(data, key, message, status)` | `{ success: true, message, data }` |
| `render_error(key, message, status, data:)` | `{ success: false, error, data }` (`data` only when the client needs more than the message) |
| `render_record(record)` | a record just saved or looked up: 404 when nil, 422 with the validation errors, else `render_success` |

Message and status come from `responses.<key>` in `config/locales/en.yml` and can be given per call; a key that doesn't exist raises. Sign-in, sign-up and token refresh return `data: { token, user }`. Two endpoints keep a body their caller dictates, and say so in a comment: the Razorpay webhook (bare `{ status }` / `{ error }`) and the health probe.

## Store settings

A store is one `Organization` row (`Store` is an alias). Its configuration is two JSON columns, and each has its own class so that `Organization` is only the store itself (its name, slug, draft or published status, team, catalogue and logo):

| Column | Read through | Checked by | Holds |
|--------|--------------|------------|-------|
| `storefront_config` | `StorefrontConfig` | `StorefrontConfigValidator` | name, look, contact and legal details, links, footer |
| `business_settings` | `BusinessSettings` | `BusinessSettingsValidator` | shipping, tax, invoice numbering, cash on delivery, returns, delivery estimates, staff emails |

The owner saves only what they changed: `effective_storefront_config` and `effective_business_settings` lay that over the defaults (`ConfigOverlay`: a nil never replaces a default). `StorefrontConfig.sanitize!` cleans a document before it is saved. To add a setting, add its default to `BusinessSettings::DEFAULTS`, its rule to the validator, the key to the permitted params in `StorefrontsController`, and read it with `organization.effective_business_settings`.

Two things are built from the documents rather than stored in them: `PublicStorefrontConfig` (the payload of `GET /storefront/config`, and the "coming soon" payload of a draft store) and `InvoiceSeller` (the seller printed on a tax invoice, saved on the order when its invoice is issued).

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
