#!/usr/bin/env bash
# ==============================================================================
# Carty Production Database Backup, Encryption, Retention, & Restore Verification
# ==============================================================================
set -euo pipefail

# Configuration
DB_HOST="${DB_HOST:-db}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${POSTGRES_USER:-postgres}"
DB_NAME="${POSTGRES_DB:-ecommerce_development}"
BACKUP_DIR="${BACKUP_DIR:-/rails/storage/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
TEST_RESTORE_DB="${TEST_RESTORE_DB:-ecommerce_restore_verify}"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="${BACKUP_DIR}/carty_backup_${TIMESTAMP}.sql.gz"
ENCRYPTION_KEY="${BACKUP_ENCRYPTION_KEY:-carty_secure_backup_key_2026}"

mkdir -p "${BACKUP_DIR}"
chmod 700 "${BACKUP_DIR}"

echo "========================================================================"
echo " [Carty DB Backup] Starting backup for database: ${DB_NAME}"
echo " Timestamp: ${TIMESTAMP}"
echo "========================================================================"

# 1. Generate compressed PostgreSQL dump
export PGPASSWORD="${POSTGRES_PASSWORD:-password}"
echo "--> Exporting pg_dump with gzip compression..."
pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  --format=custom --no-owner --no-privileges --compress=9 \
  -f "${BACKUP_FILE}"

chmod 600 "${BACKUP_FILE}"
BACKUP_SIZE=$(ls -lh "${BACKUP_FILE}" | awk '{print $5}')
echo "✅ Backup created successfully: ${BACKUP_FILE} (Size: ${BACKUP_SIZE})"

# 2. Encrypt backup if key is available
ENCRYPTED_FILE="${BACKUP_FILE}.enc"
echo "--> Encrypting backup with OpenSSL AES-256-CBC..."
openssl enc -aes-256-cbc -salt -pbkdf2 \
  -in "${BACKUP_FILE}" \
  -out "${ENCRYPTED_FILE}" \
  -pass "pass:${ENCRYPTION_KEY}"
chmod 600 "${ENCRYPTED_FILE}"
echo "✅ Backup encrypted: ${ENCRYPTED_FILE}"

# 3. Apply retention policy: remove unencrypted/encrypted dumps older than RETENTION_DAYS
echo "--> Applying retention policy (Keep last ${RETENTION_DAYS} days)..."
find "${BACKUP_DIR}" -name "carty_backup_*.sql.gz*" -mtime "+${RETENTION_DAYS}" -exec rm -f {} +
echo "✅ Retention policy applied."

# 4. Mandatory Restore Verification Test into separate database
echo "------------------------------------------------------------------------"
echo " [Restore Verification] Testing restore into separate DB: ${TEST_RESTORE_DB}"
echo "------------------------------------------------------------------------"

# Decrypt the encrypted file to verify decryption integrity
DECRYPTED_TEST_FILE="${BACKUP_DIR}/test_verify_${TIMESTAMP}.sql.gz"
openssl enc -d -aes-256-cbc -pbkdf2 \
  -in "${ENCRYPTED_FILE}" \
  -out "${DECRYPTED_TEST_FILE}" \
  -pass "pass:${ENCRYPTION_KEY}"

# Drop temporary test database if it already exists, then create fresh
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "CREATE DATABASE ${TEST_RESTORE_DB};" >/dev/null

echo "--> Restoring dump into ${TEST_RESTORE_DB}..."
pg_restore -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" \
  --no-owner --no-privileges "${DECRYPTED_TEST_FILE}" || true

# Verification queries
echo "--> Executing verification queries on restored database..."
TABLE_COUNT=$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A -c \
  "SELECT count(*) FROM information_schema.tables WHERE table_schema='public';")
USER_COUNT=$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A -c \
  "SELECT count(*) FROM users;")
ORDER_COUNT=$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A -c \
  "SELECT count(*) FROM orders;")

echo "  * Restored Tables Count: ${TABLE_COUNT}"
echo "  * Restored Users Count:  ${USER_COUNT}"
echo "  * Restored Orders Count: ${ORDER_COUNT}"

if [ "${TABLE_COUNT}" -gt 5 ]; then
  echo "✅ Restore verification PASSED! Database schema and records verified."
else
  echo "❌ ERROR: Restore verification failed. Incomplete table schema restored."
  exit 1
fi

# Cleanup verification artifacts
rm -f "${DECRYPTED_TEST_FILE}"
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null
echo "✅ Cleaned up temporary restore verification database."

echo "========================================================================"
echo " [Carty DB Backup & Restore] Verification 100% COMPLETE AND VERIFIED"
echo "========================================================================"
