#!/usr/bin/env bash
# Starts the Rails API for the browser tests on its own database (ecommerce_e2e), freshly loaded
# and seeded each run. In CI Rails runs on the runner; locally it runs in the dev `backend`
# container, since the host may not have the project's Ruby.
set -euo pipefail
cd "$(dirname "$0")/../.."

PREPARE_AND_SERVE="bin/rails db:create db:schema:load e2e:seed && exec bin/rails server -b 0.0.0.0 -p ${API_PORT}"
COMMON_ENV=(
  RAILS_ENV=test
  ACTIVE_JOB_QUEUE_ADAPTER=async
  AI_ENABLED=false
  STORE_SLUG=carty
  FRONTEND_URL="http://localhost:${FRONTEND_PORT}"
  ALLOWED_ORIGINS="http://localhost:${FRONTEND_PORT}"
  RAZORPAY_KEY_ID="${RAZORPAY_KEY_ID}"
  RAZORPAY_KEY_SECRET="${RAZORPAY_KEY_SECRET}"
  RAZORPAY_WEBHOOK_SECRET=e2e_webhook_secret
  JWT_SECRET_KEY="${JWT_SECRET_KEY}"
)

if [[ -n "${CI:-}" ]]; then
  cd backend-api
  exec env "${COMMON_ENV[@]}" \
    DATABASE_URL="postgresql://postgres:password@localhost:5432/ecommerce_e2e" \
    RAZORPAY_API_BASE="http://localhost:${FAKE_RAZORPAY_PORT}/v1" \
    bash -c "${PREPARE_AND_SERVE}"
fi

docker rm -f carty-e2e-backend >/dev/null 2>&1 || true
env_flags=()
for pair in "${COMMON_ENV[@]}"; do env_flags+=(-e "$pair"); done
exec docker compose run --rm --no-deps --name carty-e2e-backend -p "${API_PORT}:${API_PORT}" \
  "${env_flags[@]}" \
  -e DATABASE_URL="postgresql://postgres:password@db:5432/ecommerce_e2e" \
  -e RAZORPAY_API_BASE="http://host.docker.internal:${FAKE_RAZORPAY_PORT}/v1" \
  backend bash -c "${PREPARE_AND_SERVE}"
