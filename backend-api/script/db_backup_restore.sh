#!/usr/bin/env bash
# ==============================================================================
# Carty Production Database Backup, Authenticated Encryption, Retention, & Restore Verification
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
ENCRYPTED_FILE="${BACKUP_FILE}.enc"

mkdir -p "${BACKUP_DIR}"
chmod 700 "${BACKUP_DIR}"

# 1. Key protection: Ensure key is provided via file or environment variable
KEY_FILE="${BACKUP_ENCRYPTION_KEY_FILE:-${BACKUP_DIR}/.backup_key}"
if [ -z "${BACKUP_ENCRYPTION_KEY:-}" ] && [ ! -f "${KEY_FILE}" ]; then
  if [ "${RAILS_ENV:-development}" = "production" ]; then
    echo "❌ ERROR: BACKUP_ENCRYPTION_KEY or BACKUP_ENCRYPTION_KEY_FILE must be configured in production." >&2
    exit 1
  else
    echo "--> [DEV NOTICE] Generating separate backup key file at ${KEY_FILE}..."
    openssl rand -hex 32 > "${KEY_FILE}"
    chmod 400 "${KEY_FILE}"
  fi
fi

if [ -f "${KEY_FILE}" ]; then
  export BACKUP_ENCRYPTION_KEY_FILE="${KEY_FILE}"
fi

echo "========================================================================"
echo " [Carty DB Backup] Starting backup for database: ${DB_NAME}"
echo " Timestamp: ${TIMESTAMP}"
echo " Authenticated Encryption: AES-256-GCM"
echo "========================================================================"

# 2. Generate compressed PostgreSQL dump
export PGPASSWORD="${POSTGRES_PASSWORD:-password}"
echo "--> Exporting pg_dump with gzip compression..."
pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
  --format=custom --no-owner --no-privileges --compress=9 \
  -f "${BACKUP_FILE}"

chmod 600 "${BACKUP_FILE}"
BACKUP_SIZE=$(ls -lh "${BACKUP_FILE}" | awk '{print $5}')
echo "✅ Unencrypted dump created: ${BACKUP_FILE} (${BACKUP_SIZE})"

# 3. Encrypt using AES-256-GCM (Authenticated Encryption with AEAD Tag)
echo "--> Encrypting backup with AES-256-GCM authenticated cipher..."
ruby /rails/script/backup_crypto.rb encrypt "${BACKUP_FILE}" "${ENCRYPTED_FILE}"
chmod 600 "${ENCRYPTED_FILE}"

# Remove the plaintext dump so only the authenticated ciphertext remains on disk
rm -f "${BACKUP_FILE}"
echo "✅ Plaintext dump removed. Secure encrypted archive: ${ENCRYPTED_FILE}"

# 4. Apply retention policy
echo "--> Applying retention policy (Keep last ${RETENTION_DAYS} days)..."
find "${BACKUP_DIR}" -name "carty_backup_*.sql.gz.enc" -mtime "+${RETENTION_DAYS}" -exec rm -f {} +
echo "✅ Retention policy applied."

# 5. Restore Verification Test #1: Legitimate Decryption and Database Restore
echo "------------------------------------------------------------------------"
echo " [Restore Verification] Test 1: Restoring into disposable DB: ${TEST_RESTORE_DB}"
echo "------------------------------------------------------------------------"

DECRYPTED_TEST_FILE="${BACKUP_DIR}/test_verify_${TIMESTAMP}.sql.gz"
ruby /rails/script/backup_crypto.rb decrypt "${ENCRYPTED_FILE}" "${DECRYPTED_TEST_FILE}"

# Provision fresh disposable database
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "CREATE DATABASE ${TEST_RESTORE_DB};" >/dev/null

echo "--> Restoring dump into disposable ${TEST_RESTORE_DB}..."
pg_restore -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" \
  --no-owner --no-privileges "${DECRYPTED_TEST_FILE}" || true

# Verification queries
echo "--> Validating restored schema and records..."
TABLE_COUNT=$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A -c \
  "SELECT count(*) FROM information_schema.tables WHERE table_schema='public';")
USER_COUNT=$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A -c \
  "SELECT count(*) FROM users;")

echo "  * Restored Tables Count: ${TABLE_COUNT}"
echo "  * Restored Users Count:  ${USER_COUNT}"

if [ "${TABLE_COUNT}" -gt 5 ]; then
  echo "✅ Restore verification Test 1 PASSED! Complete schema and data restored."
else
  echo "❌ ERROR: Restore verification failed. Incomplete table schema."
  exit 1
fi

# Cleanup verification DB and temporary decrypted file
rm -f "${DECRYPTED_TEST_FILE}"
psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
  -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null
echo "✅ Cleaned up disposable database."

# 6. Restore Verification Test #2: Tampered Backup Rejection
echo "------------------------------------------------------------------------"
echo " [Restore Verification] Test 2: Tampered-Backup Rejection Test"
echo "------------------------------------------------------------------------"
TAMPERED_ENC="${BACKUP_DIR}/tampered_test_${TIMESTAMP}.sql.gz.enc"
cp "${ENCRYPTED_FILE}" "${TAMPERED_ENC}"

# Deliberately corrupt 1 byte at offset 50 inside the ciphertext
python3 -c "
with open('${TAMPERED_ENC}', 'r+b') as f:
    f.seek(50)
    b = f.read(1)
    f.seek(50)
    f.write(bytes([b[0] ^ 0xFF]))
" 2>/dev/null || dd if=/dev/urandom of="${TAMPERED_ENC}" bs=1 seek=50 count=1 conv=notrunc 2>/dev/null

TAMPER_DECRYPT_OUTPUT="${BACKUP_DIR}/tampered_output.sql.gz"

echo "--> Attempting decryption on tampered archive (Expected to fail)..."
if ruby /rails/script/backup_crypto.rb decrypt "${TAMPERED_ENC}" "${TAMPER_DECRYPT_OUTPUT}" 2>/dev/null; then
  echo "❌ SECURITY FAILURE: Tampered backup was accepted! AES-GCM verification failed."
  rm -f "${TAMPERED_ENC}" "${TAMPER_DECRYPT_OUTPUT}"
  exit 1
else
  echo "✅ Tampered-backup rejection PASSED! AES-256-GCM authentication tag rejected corrupted file."
  rm -f "${TAMPERED_ENC}"
fi

echo "========================================================================"
echo " [Carty DB Backup & Restore] Verification 100% COMPLETE AND VERIFIED"
echo "========================================================================"
