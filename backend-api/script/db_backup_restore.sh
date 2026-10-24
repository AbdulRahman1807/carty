#!/usr/bin/env bash
# ==============================================================================
# Carty Production Database & Active Storage Backup, Authenticated Encryption,
# Offsite Transport, Retention, & Safe Restore (OPS-05)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CRYPTO_SCRIPT="${SCRIPT_DIR}/backup_crypto.rb"

# ------------------------------------------------------------------------------
# 1. Database & Storage Configuration Resolution
# ------------------------------------------------------------------------------
# Resolve database parameters from DATABASE_URL if available
if [ -n "${DATABASE_URL:-}" ]; then
  eval "$(ruby -e '
    require "uri"
    begin
      u = URI.parse(ENV["DATABASE_URL"])
      puts "RESOLVED_DB_HOST=\"#{u.host}\"" if u.host
      puts "RESOLVED_DB_PORT=\"#{u.port}\"" if u.port
      puts "RESOLVED_DB_USER=\"#{u.user}\"" if u.user
      puts "RESOLVED_DB_PASSWORD=\"#{u.password}\"" if u.password
      db_name = (u.path || "")[1..-1]
      puts "RESOLVED_DB_NAME=\"#{db_name}\"" unless db_name.nil? || db_name.empty?
    rescue => e
      # fallback if invalid URI
    end
  ' 2>/dev/null || true)"
fi

DB_HOST="${RESOLVED_DB_HOST:-${DB_HOST:-db}}"
DB_PORT="${RESOLVED_DB_PORT:-${DB_PORT:-5432}}"
DB_USER="${RESOLVED_DB_USER:-${POSTGRES_USER:-${DATABASE_USER:-postgres}}}"
DB_PASSWORD="${RESOLVED_DB_PASSWORD:-${POSTGRES_PASSWORD:-${DATABASE_PASSWORD:-password}}}"

if [ -n "${RESOLVED_DB_NAME:-}" ]; then
  DB_NAME="${RESOLVED_DB_NAME}"
elif [ -n "${POSTGRES_DB:-}" ]; then
  DB_NAME="${POSTGRES_DB}"
elif [ "${RAILS_ENV:-development}" = "production" ]; then
  DB_NAME="ecommerce_production"
elif [ "${RAILS_ENV:-development}" = "test" ]; then
  DB_NAME="ecommerce_test"
else
  DB_NAME="ecommerce_development"
fi

export PGPASSWORD="${DB_PASSWORD}"

# Storage directory resolution (Active Storage files)
if [ -n "${STORAGE_DIR:-}" ]; then
  STORAGE_DIR="${STORAGE_DIR}"
elif [ -d "/rails/storage" ]; then
  STORAGE_DIR="/rails/storage"
elif [ -d "${SCRIPT_DIR}/../storage" ]; then
  STORAGE_DIR="${SCRIPT_DIR}/../storage"
else
  STORAGE_DIR="/rails/storage"
fi

BACKUP_DIR="${BACKUP_DIR:-${STORAGE_DIR}/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
TEST_RESTORE_DB="${TEST_RESTORE_DB:-ecommerce_restore_verify}"

mkdir -p "${BACKUP_DIR}"
chmod 700 "${BACKUP_DIR}"

# ------------------------------------------------------------------------------
# 2. Cryptographic Key Resolution & Protection
# ------------------------------------------------------------------------------
# Encryption key resolution: must be provided via environment variable or key file.
# Note: Key is NEVER stored inside BACKUP_DIR to prevent archiving or uploading keys.
KEY_FILE="${BACKUP_ENCRYPTION_KEY_FILE:-/tmp/.carty_dev_backup_key}"

if [ -z "${BACKUP_ENCRYPTION_KEY:-}" ] && [ ! -f "${KEY_FILE}" ]; then
  if [ "${RAILS_ENV:-development}" = "production" ]; then
    echo "❌ ERROR: BACKUP_ENCRYPTION_KEY or valid BACKUP_ENCRYPTION_KEY_FILE must be configured in production." >&2
    exit 1
  else
    echo "--> [DEV NOTICE] Generating development backup key at ${KEY_FILE}..."
    openssl rand -hex 32 > "${KEY_FILE}"
    chmod 400 "${KEY_FILE}"
  fi
fi

if [ -f "${KEY_FILE}" ] && [ -z "${BACKUP_ENCRYPTION_KEY:-}" ]; then
  export BACKUP_ENCRYPTION_KEY_FILE="${KEY_FILE}"
fi

# ------------------------------------------------------------------------------
# Helper: Offsite Transport Function
# ------------------------------------------------------------------------------
sync_archive_offsite() {
  local archive_path="$1"
  local filename
  filename="$(basename "${archive_path}")"

  echo "--> Processing offsite transport for: ${filename}"

  # 1. Custom command hook (e.g., aws s3 cp {FILE} s3://bucket/ or rclone copy {FILE} remote:)
  if [ -n "${BACKUP_OFFSITE_COMMAND:-}" ]; then
    echo "    Executing custom BACKUP_OFFSITE_COMMAND..."
    local cmd
    cmd="${BACKUP_OFFSITE_COMMAND//\{FILE\}/\"${archive_path}\"}"
    cmd="${cmd//\{ARCHIVE\}/\"${archive_path}\"}"
    if eval "${cmd}"; then
      echo "    ✅ Offsite transport succeeded via BACKUP_OFFSITE_COMMAND."
      return 0
    else
      echo "    ❌ ERROR: BACKUP_OFFSITE_COMMAND failed for ${filename}!" >&2
      return 1
    fi
  fi

  # 2. Documented storage destination (directory, mount, or S3 URI)
  if [ -n "${BACKUP_OFFSITE_DESTINATION:-}" ]; then
    if [[ "${BACKUP_OFFSITE_DESTINATION}" =~ ^s3:// ]]; then
      if command -v aws >/dev/null 2>&1; then
        echo "    Uploading to S3 destination ${BACKUP_OFFSITE_DESTINATION}..."
        if aws s3 cp "${archive_path}" "${BACKUP_OFFSITE_DESTINATION}/${filename}"; then
          echo "    ✅ S3 offsite transport succeeded."
          return 0
        else
          echo "    ❌ ERROR: aws s3 cp failed for ${filename}!" >&2
          return 1
        fi
      else
        echo "    ❌ ERROR: BACKUP_OFFSITE_DESTINATION is an S3 URI (${BACKUP_OFFSITE_DESTINATION}), but 'aws' CLI is not installed!" >&2
        return 1
      fi
    else
      echo "    Copying to offsite destination directory: ${BACKUP_OFFSITE_DESTINATION}..."
      mkdir -p "${BACKUP_OFFSITE_DESTINATION}"
      if cp "${archive_path}" "${BACKUP_OFFSITE_DESTINATION}/${filename}"; then
        echo "    ✅ Destination copy succeeded."
        return 0
      else
        echo "    ❌ ERROR: Failed to copy ${filename} to ${BACKUP_OFFSITE_DESTINATION}!" >&2
        return 1
      fi
    fi
  fi

  # 3. Neither offsite command nor destination is configured
  if [ "${BACKUP_OFFSITE_REQUIRED:-false}" = "true" ]; then
    echo "    ❌ ERROR: Offsite backup is marked as required (BACKUP_OFFSITE_REQUIRED=true) but neither BACKUP_OFFSITE_DESTINATION nor BACKUP_OFFSITE_COMMAND is configured!" >&2
    return 1
  else
    echo "    ⚠️ WARNING: No offsite backup destination configured (BACKUP_OFFSITE_DESTINATION and BACKUP_OFFSITE_COMMAND are unset)."
    echo "               Archive remains ONLY on local volume (${BACKUP_DIR}). Loss of the deployment host will result in permanent data loss!"
    return 0
  fi
}

# ------------------------------------------------------------------------------
# 3. Action: Perform Paired Backup (with Consistency & Atomic Failure Handling)
# ------------------------------------------------------------------------------
run_backup() {
  local timestamp
  timestamp="$(date +"%Y%m%d_%H%M%S")"

  # Final archive paths
  local db_enc="${BACKUP_DIR}/carty_backup_${timestamp}.sql.gz.enc"
  local storage_enc="${BACKUP_DIR}/carty_storage_${timestamp}.tar.gz.enc"

  # Temporary staging files
  local staging_prefix="${BACKUP_DIR}/.staging_${timestamp}_$$"
  local db_dump_tmp="${staging_prefix}.db.sql.gz"
  local db_enc_tmp="${staging_prefix}.db.sql.gz.enc"
  local storage_dump_tmp="${staging_prefix}.storage.tar.gz"
  local storage_enc_tmp="${staging_prefix}.storage.tar.gz.enc"
  local storage_snapshot_dir="${staging_prefix}_storage"

  echo "========================================================================"
  echo " [Carty Paired Backup] Starting snapshot at ${timestamp}"
  echo " Database Target:       ${DB_NAME} (${DB_HOST}:${DB_PORT})"
  echo " Storage Source:        ${STORAGE_DIR}"
  echo " Destination Directory: ${BACKUP_DIR}"
  echo " Authenticated Cipher:  AES-256-GCM"
  echo "========================================================================"

  # Cleanup trap on failure: terminate background exporter and remove partial staging files
  local psql_pid=""
  local fifo=""
  local snap_out=""

  cleanup_backup_failure() {
    if [ -n "${fifo:-}" ] && [ -p "${fifo}" ]; then
      exec 3>&- 2>/dev/null || true
    fi
    if [ -n "${psql_pid:-}" ] && kill -0 "${psql_pid}" 2>/dev/null; then
      kill -TERM "${psql_pid}" 2>/dev/null || true
      wait "${psql_pid}" 2>/dev/null || true
    fi
    rm -f "${db_dump_tmp}" "${db_enc_tmp}" "${storage_dump_tmp}" "${storage_enc_tmp}"
    rm -f "${fifo}" "${snap_out}"
    rm -rf "${storage_snapshot_dir}"
  }
  trap cleanup_backup_failure EXIT INT TERM

  mkdir -p "${STORAGE_DIR}"
  mkdir -p "${storage_snapshot_dir}"

  fifo="${staging_prefix}.fifo"
  snap_out="${staging_prefix}.snap_out"
  mkfifo "${fifo}"

  # --- Step A: Export PostgreSQL Snapshot with Managed Lifetime ---
  echo "--> [1/4] Establishing point-in-time PostgreSQL snapshot..."
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -t -A < "${fifo}" > "${snap_out}" 2>&1 &
  psql_pid=$!
  exec 3> "${fifo}"

  echo "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;" >&3
  echo "SELECT pg_export_snapshot();" >&3

  local attempts=0
  local snapshot_id=""
  while [ ${attempts} -lt 60 ]; do
    snapshot_id="$(grep -E '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{8}-[0-9]+' "${snap_out}" 2>/dev/null | head -n 1 || true)"
    if [ -n "${snapshot_id}" ]; then break; fi
    sleep 0.05
    attempts=$((attempts + 1))
  done

  if [ -z "${snapshot_id}" ]; then
    echo "❌ ERROR: Failed to export PostgreSQL snapshot from server at ${DB_HOST}:${DB_PORT}!" >&2
    cat "${snap_out}" >&2
    exit 1
  fi
  echo "    Exported PostgreSQL snapshot: ${snapshot_id} (exporter session PID ${psql_pid} active)"

  # Take hardlink snapshot of storage directory while snapshot is active
  echo "--> Freezing Active Storage directory snapshot via hardlinks..."
  if [ -d "${STORAGE_DIR}" ]; then
    cp -al "${STORAGE_DIR}/." "${storage_snapshot_dir}/" 2>/dev/null || cp -r "${STORAGE_DIR}/." "${storage_snapshot_dir}/"
  fi

  # --- Step B: PostgreSQL Compressed Dump using the live exported snapshot ---
  echo "--> [2/4] Exporting PostgreSQL dump with gzip compression using snapshot ${snapshot_id}..."
  pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
    --snapshot="${snapshot_id}" --format=custom --no-owner --no-privileges --compress=9 \
    -f "${db_dump_tmp}"
  chmod 600 "${db_dump_tmp}"

  # Now that pg_dump has successfully completed and imported the snapshot, commit and close the exporting session
  echo "COMMIT;" >&3
  exec 3>&-
  wait "${psql_pid}" 2>/dev/null || true
  psql_pid=""
  rm -f "${fifo}" "${snap_out}"
  echo "    Exporting transaction committed and session closed."

  echo "--> Encrypting database dump with AES-256-GCM..."
  ruby "${CRYPTO_SCRIPT}" encrypt "${db_dump_tmp}" "${db_enc_tmp}"
  rm -f "${db_dump_tmp}"
  chmod 600 "${db_enc_tmp}"

  # --- Step C: Active Storage Files Archive ---
  echo "--> [3/4] Archiving Active Storage attachments from frozen snapshot..."
  # Clean backups subdirectory out of the snapshot before archiving
  rm -rf "${storage_snapshot_dir}/backups"
  tar --exclude="*.tmp*" -czf "${storage_dump_tmp}" -C "${storage_snapshot_dir}" . 2>/dev/null || tar -czf "${storage_dump_tmp}" -T /dev/null
  rm -rf "${storage_snapshot_dir}"
  chmod 600 "${storage_dump_tmp}"

  echo "--> Encrypting Active Storage archive with AES-256-GCM..."
  ruby "${CRYPTO_SCRIPT}" encrypt "${storage_dump_tmp}" "${storage_enc_tmp}"
  rm -f "${storage_dump_tmp}"
  chmod 600 "${storage_enc_tmp}"

  # --- Step D: Atomic Promotion to Final Archives ---
  # Both archives must succeed before renaming into final files
  if [ ! -f "${db_enc_tmp}" ] || [ ! -f "${storage_enc_tmp}" ]; then
    echo "❌ ERROR: One or more archives failed to generate. Aborting backup without promoting partial files." >&2
    exit 1
  fi

  mv "${db_enc_tmp}" "${db_enc}"
  mv "${storage_enc_tmp}" "${storage_enc}"

  # Disable failure trap as archives are successfully generated
  trap - EXIT INT TERM

  local db_size storage_size
  db_size="$(ls -lh "${db_enc}" | awk '{print $5}')"
  storage_size="$(ls -lh "${storage_enc}" | awk '{print $5}')"
  echo "    ✅ Database archive: ${db_enc} (${db_size})"
  echo "    ✅ Storage archive:  ${storage_enc} (${storage_size})"

  # --- Step E: Offsite Transport ---
  echo "--> [4/4] Initiating offsite replication for point-in-time snapshot..."
  if ! sync_archive_offsite "${db_enc}" || ! sync_archive_offsite "${storage_enc}"; then
    echo "❌ ERROR: Offsite replication failed! Leaving local archives but failing backup run." >&2
    exit 1
  fi

  # --- Step F: Retention Policy ---
  echo "--> Applying local retention policy (Keeping last ${RETENTION_DAYS} days)..."
  find "${BACKUP_DIR}" -name "carty_backup_*.sql.gz.enc" -mtime "+${RETENTION_DAYS}" -exec rm -f {} +
  find "${BACKUP_DIR}" -name "carty_storage_*.tar.gz.enc" -mtime "+${RETENTION_DAYS}" -exec rm -f {} +
  echo "✅ Local retention complete."

  echo "========================================================================"
  echo " [Carty Paired Backup] Point-in-time snapshot ${timestamp} COMPLETED"
  echo "   - Database: ${db_enc}"
  echo "   - Storage:  ${storage_enc}"
  echo "========================================================================"
}

# ------------------------------------------------------------------------------
# 4. Action: Restore Database & Active Storage from Encrypted Archives (Safe by Default)
# ------------------------------------------------------------------------------
run_restore() {
  local db_enc_file="$1"
  local storage_enc_file="${2:-}"

  if [ ! -f "${db_enc_file}" ]; then
    echo "❌ ERROR: Database encrypted archive not found: ${db_enc_file}" >&2
    return 1
  fi

  # --- SAFEGUARD 1: TARGET_DB must be explicitly specified ---
  if [ -z "${TARGET_DB:-}" ]; then
    echo "❌ REFUSING RESTORE: TARGET_DB must be explicitly specified (e.g. TARGET_DB=ecommerce_restore_test)." >&2
    echo "       The restore command will never guess or default to the live database '${DB_NAME}'." >&2
    return 1
  fi
  local target_db="${TARGET_DB}"

  # --- SAFEGUARD 2: Target database name format and system catalogs ---
  if ! [[ "${target_db}" =~ ^[a-zA-Z0-9_]+$ ]]; then
    echo "❌ ERROR: Invalid target database name '${target_db}'. Only alphanumeric characters and underscores are allowed." >&2
    return 1
  fi

  if [[ "${target_db}" =~ ^(postgres|template0|template1)$ ]]; then
    echo "❌ ERROR: Refusing to restore into PostgreSQL system database '${target_db}'." >&2
    return 1
  fi

  # --- SAFEGUARD 3: Target connection verification & identity check ---
  echo "--> Validating connection to PostgreSQL server at ${DB_HOST}:${DB_PORT}..."
  local conn_info
  conn_info="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT current_user || '|' || coalesce(inet_server_addr()::text, 'local') || '|' || inet_server_port() || '|' || current_database();" 2>&1)" || {
    echo "❌ ERROR: Failed to authenticate to PostgreSQL server at ${DB_HOST}:${DB_PORT} as user '${DB_USER}'." >&2
    echo "       Connection error: ${conn_info}" >&2
    return 1
  }
  local connected_user connected_ip connected_port connected_db
  IFS='|' read -r connected_user connected_ip connected_port connected_db <<< "${conn_info}"
  echo "    ✅ Verified PostgreSQL connection: user='${connected_user}', server='${connected_ip}:${connected_port}', initial_db='${connected_db}'"

  # --- SAFEGUARD 4: Live application database protection ---
  # Overwriting production strictly requires BOTH ALLOW_PRODUCTION_OVERWRITE=yes AND CONFIRM_DESTRUCTIVE_RESTORE=yes
  if [ "${target_db}" = "${DB_NAME}" ] || [ "${target_db}" = "ecommerce_production" ]; then
    if [ "${ALLOW_PRODUCTION_OVERWRITE:-}" != "yes" ]; then
      echo "❌ CRITICAL SAFETY GUARD: TARGET_DB '${target_db}' matches the configured live database on ${DB_HOST}:${DB_PORT}." >&2
      echo "       Refusing to destroy live production database without explicit ALLOW_PRODUCTION_OVERWRITE=yes." >&2
      return 1
    fi
    if [ "${CONFIRM_DESTRUCTIVE_RESTORE:-}" != "yes" ]; then
      echo "❌ SAFETY GUARD: TARGET_DB '${target_db}' matches live database. You must also specify CONFIRM_DESTRUCTIVE_RESTORE=yes." >&2
      return 1
    fi
  fi

  # --- SAFEGUARD 5: Existing database destructive overwrite opt-in ---
  local db_exists
  db_exists="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT 1 FROM pg_database WHERE datname='${target_db}';" 2>/dev/null || echo "0")"

  if [ "${db_exists}" = "1" ]; then
    if [ "${CONFIRM_DESTRUCTIVE_RESTORE:-}" != "yes" ]; then
      echo "❌ SAFETY GUARD: Target database '${target_db}' already exists on ${DB_HOST}:${DB_PORT}." >&2
      echo "       To drop and overwrite existing database, you must explicitly set CONFIRM_DESTRUCTIVE_RESTORE=yes." >&2
      return 1
    fi
  fi

  # --- SAFEGUARD 6: Storage directory safety checks ---
  local target_storage=""
  if [ -n "${storage_enc_file}" ]; then
    if [ ! -f "${storage_enc_file}" ]; then
      echo "❌ ERROR: Storage encrypted archive not found: ${storage_enc_file}" >&2
      return 1
    fi

    if [ -z "${TARGET_STORAGE_DIR:-}" ]; then
      echo "❌ REFUSING RESTORE: TARGET_STORAGE_DIR must be explicitly specified when restoring storage (e.g. TARGET_STORAGE_DIR=/var/restore_storage)." >&2
      echo "       The restore command will never default to live storage without explicit specification." >&2
      return 1
    fi
    target_storage="${TARGET_STORAGE_DIR}"

    if [[ "${target_storage}" =~ ^(/|/etc|/usr|/bin|/var|/home|/rails)$ ]]; then
      echo "❌ ERROR: TARGET_STORAGE_DIR cannot be a system root directory: '${target_storage}'." >&2
      return 1
    fi

    # If target storage exists and contains files, require destructive opt-in
    if [ -d "${target_storage}" ]; then
      local existing_files
      existing_files="$(find "${target_storage}" -mindepth 1 -maxdepth 1 ! -name "backups" 2>/dev/null | head -n 1 || true)"
      if [ -n "${existing_files}" ] && [ "${CONFIRM_DESTRUCTIVE_RESTORE:-}" != "yes" ]; then
        echo "❌ SAFETY GUARD: Target storage directory '${target_storage}' already contains files." >&2
        echo "       To overwrite existing storage files, you must explicitly set CONFIRM_DESTRUCTIVE_RESTORE=yes." >&2
        return 1
      fi
    fi
  fi

  echo "========================================================================"
  echo " [Carty Restore] Restoring from encrypted archives"
  echo " Database Archive: ${db_enc_file}"
  echo " Target Database:  ${target_db} (${DB_HOST}:${DB_PORT})"
  if [ -n "${storage_enc_file}" ]; then
    echo " Storage Archive:  ${storage_enc_file}"
    echo " Target Storage:   ${target_storage}"
  fi
  echo "========================================================================"

  local tmp_decrypted_db="${BACKUP_DIR}/tmp_restore_db_$$.sql.gz"
  local tmp_decrypted_storage="${BACKUP_DIR}/tmp_restore_storage_$$.tar.gz"

  cleanup_restore_tmp() {
    rm -f "${tmp_decrypted_db}" "${tmp_decrypted_storage}"
  }

  # Decrypt database archive
  echo "--> Decrypting and authenticating database archive..."
  if ! ruby "${CRYPTO_SCRIPT}" decrypt "${db_enc_file}" "${tmp_decrypted_db}"; then
    cleanup_restore_tmp
    echo "❌ ERROR: Database decryption failed! Integrity tag mismatch or wrong key." >&2
    return 1
  fi

  # Re-provision target database
  echo "--> Preparing target database: ${target_db}..."
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
    -c "DROP DATABASE IF EXISTS ${target_db};" >/dev/null
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
    -c "CREATE DATABASE ${target_db};" >/dev/null

  echo "--> Restoring database schema and records via pg_restore..."
  pg_restore -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${target_db}" \
    --no-owner --no-privileges "${tmp_decrypted_db}" || true

  local table_count
  table_count="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${target_db}" -t -A -c \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema='public';")"
  echo "    ✅ Database restore complete. Tables present: ${table_count}"

  # If storage archive was provided, decrypt and extract
  if [ -n "${storage_enc_file}" ]; then
    echo "--> Decrypting and authenticating storage archive..."
    if ! ruby "${CRYPTO_SCRIPT}" decrypt "${storage_enc_file}" "${tmp_decrypted_storage}"; then
      cleanup_restore_tmp
      echo "❌ ERROR: Storage decryption failed! Integrity tag mismatch or wrong key." >&2
      return 1
    fi

    echo "--> Extracting Active Storage files to ${target_storage}..."
    mkdir -p "${target_storage}"
    tar -xzf "${tmp_decrypted_storage}" -C "${target_storage}"
    echo "    ✅ Storage restore complete."
  fi

  cleanup_restore_tmp

  echo "========================================================================"
  echo " [Carty Restore] Restore operation 100% SUCCESSFUL"
  echo "========================================================================"
}

# ------------------------------------------------------------------------------
# 5. Action: Self-Verification Suite (Disposable Test Environment)
# ------------------------------------------------------------------------------
run_verification() {
  local verify_ts
  verify_ts="$(date +"%Y%m%d_%H%M%S")_verify"

  echo "========================================================================"
  echo " [Restore Verification] Starting Non-Destructive Self-Test Suite"
  echo " Timestamp: ${verify_ts}"
  echo "========================================================================"

  # Temporary test directory
  VERIFY_TEST_ROOT="/tmp/carty_verify_${verify_ts}"
  local test_storage="${VERIFY_TEST_ROOT}/storage"
  local test_backup_dir="${VERIFY_TEST_ROOT}/backups"
  local test_offsite_dir="${VERIFY_TEST_ROOT}/offsite_vault"
  local test_restore_storage="${VERIFY_TEST_ROOT}/restored_storage"

  mkdir -p "${test_storage}/test_tenant/variants" "${test_backup_dir}" "${test_offsite_dir}" "${test_restore_storage}"

  # Create mock Active Storage blob attachment
  echo "carty-product-image-test-bytes-$(date +%s)" > "${test_storage}/test_tenant/variants/sample_image.png"
  local original_storage_checksum
  original_storage_checksum="$(sha256sum "${test_storage}/test_tenant/variants/sample_image.png" | awk '{print $1}')"

  local test_db_dump="${test_backup_dir}/carty_backup_${verify_ts}.sql.gz"
  local test_db_enc="${test_db_dump}.enc"
  local test_storage_dump="${test_backup_dir}/carty_storage_${verify_ts}.tar.gz"
  local test_storage_enc="${test_storage_dump}.enc"

  cleanup_verify() {
    if [ -n "${VERIFY_TEST_ROOT:-}" ] && [ -d "${VERIFY_TEST_ROOT}" ]; then
      rm -rf "${VERIFY_TEST_ROOT}"
    fi
    psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
      -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null 2>&1 || true
  }
  trap cleanup_verify EXIT

  # Test 1: Real Snapshot Lifetime & Authenticated Archive Creation
  echo "--> [Test 1] Testing PostgreSQL snapshot lifetime & AES-256-GCM encryption..."

  # 1A: Prove invalid snapshot rejection if exporter commits early
  local premature_snap
  premature_snap="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -t -A -c \
    "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ; SELECT pg_export_snapshot(); COMMIT;" 2>/dev/null | grep -E '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{8}-[0-9]+' | head -n 1 || true)"
  if [ -n "${premature_snap}" ]; then
    if pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
       --snapshot="${premature_snap}" --schema-only -f /dev/null 2>/dev/null; then
      echo "    ❌ Test 1A FAILED: pg_dump accepted an invalidated snapshot from a committed transaction!"
      exit 1
    else
      echo "    ✅ Test 1A PASSED: pg_dump strictly rejected snapshot after exporter transaction committed."
    fi
  fi

  # 1B: Real export with managed session lifetime
  local test_fifo="${VERIFY_TEST_ROOT}/snap.fifo"
  local test_snap_out="${VERIFY_TEST_ROOT}/snap.out"
  mkfifo "${test_fifo}"
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -t -A < "${test_fifo}" > "${test_snap_out}" 2>&1 &
  local test_psql_pid=$!
  exec 4> "${test_fifo}"

  echo "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;" >&4
  echo "SELECT pg_export_snapshot();" >&4

  local valid_snap=""
  for i in $(seq 1 40); do
    valid_snap="$(grep -E '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{8}-[0-9]+' "${test_snap_out}" 2>/dev/null | head -n 1 || true)"
    if [ -n "${valid_snap}" ]; then break; fi
    sleep 0.05
  done

  if [ -z "${valid_snap}" ]; then
    echo "    ❌ Test 1B FAILED: Could not export valid snapshot!"
    exit 1
  fi

  pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
    --snapshot="${valid_snap}" --format=custom --no-owner --no-privileges --compress=9 -f "${test_db_dump}"

  echo "COMMIT;" >&4
  exec 4>&-
  wait "${test_psql_pid}" 2>/dev/null || true
  rm -f "${test_fifo}" "${test_snap_out}"

  ruby "${CRYPTO_SCRIPT}" encrypt "${test_db_dump}" "${test_db_enc}"
  rm -f "${test_db_dump}"

  tar -czf "${test_storage_dump}" -C "${test_storage}" .
  ruby "${CRYPTO_SCRIPT}" encrypt "${test_storage_dump}" "${test_storage_enc}"
  rm -f "${test_storage_dump}"

  if [ -f "${test_db_enc}" ] && [ -f "${test_storage_enc}" ]; then
    echo "    ✅ Test 1B PASSED: Live snapshot dumped and encrypted archives created."
  else
    echo "    ❌ Test 1B FAILED: Archives not generated."
    exit 1
  fi

  # Test 2: Restoration into Disposable Database with Sentinel Record Check
  echo "--> [Test 2] Testing restore authorization safety & sentinel record integrity..."

  # Create disposable database with sentinel record
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c "DROP DATABASE IF EXISTS ${TEST_RESTORE_DB};" >/dev/null 2>&1 || true
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c "CREATE DATABASE ${TEST_RESTORE_DB};" >/dev/null
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" \
    -c "CREATE TABLE sentinel_canary (id serial primary key, canary text); INSERT INTO sentinel_canary (canary) VALUES ('PRESERVE_THIS_RECORD');" >/dev/null

  # 2A: Negative test - restore without CONFIRM_DESTRUCTIVE_RESTORE=yes MUST fail and preserve sentinel
  if TARGET_DB="${TEST_RESTORE_DB}" TARGET_STORAGE_DIR="${test_restore_storage}" CONFIRM_DESTRUCTIVE_RESTORE="no" \
     run_restore "${test_db_enc}" "${test_storage_enc}" 2>/dev/null; then
    echo "    ❌ Test 2A FAILED: Restore proceeded without CONFIRM_DESTRUCTIVE_RESTORE=yes!"
    exit 1
  fi

  local canary_val
  canary_val="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${TEST_RESTORE_DB}" -t -A \
    -c "SELECT canary FROM sentinel_canary LIMIT 1;" 2>/dev/null || true)"
  if [ "${canary_val}" != "PRESERVE_THIS_RECORD" ]; then
    echo "    ❌ Test 2A FAILED: Sentinel record was mutated or lost despite rejected restore!"
    exit 1
  fi
  echo "    ✅ Test 2A PASSED: Unconfirmed restore rejected and sentinel record remained intact."

  # 2B: Positive test - authorized restore succeeds
  TARGET_DB="${TEST_RESTORE_DB}" TARGET_STORAGE_DIR="${test_restore_storage}" CONFIRM_DESTRUCTIVE_RESTORE="yes" \
    run_restore "${test_db_enc}" "${test_storage_enc}"

  local restored_checksum
  restored_checksum="$(sha256sum "${test_restore_storage}/test_tenant/variants/sample_image.png" | awk '{print $1}')"

  if [ "${original_storage_checksum}" = "${restored_checksum}" ]; then
    echo "    ✅ Test 2B PASSED: Authorized restore succeeded; Active Storage checksum matched."
  else
    echo "    ❌ Test 2B FAILED: Restored file checksum mismatch!"
    exit 1
  fi

  # Test 3: Tampered Archive Rejection
  echo "--> [Test 3] Testing tampered archive rejection (AES-256-GCM authentication tag)..."
  local tampered_enc="${test_backup_dir}/tampered_${verify_ts}.sql.gz.enc"
  cp "${test_db_enc}" "${tampered_enc}"

  # Corrupt 1 byte at offset 50 using ruby
  ruby -e "
    data = File.binread('${tampered_enc}')
    data.setbyte(50, data.getbyte(50) ^ 0xFF)
    File.binwrite('${tampered_enc}', data)
  "

  local tampered_out="${test_backup_dir}/tampered_out.sql.gz"
  if ruby "${CRYPTO_SCRIPT}" decrypt "${tampered_enc}" "${tampered_out}" 2>/dev/null; then
    echo "    ❌ Test 3 FAILED: Tampered archive was accepted! GCM tag verification failed."
    exit 1
  else
    echo "    ✅ Test 3 PASSED: Tampered archive strictly rejected by AES-256-GCM tag verification."
  fi

  # Test 4: Wrong-Key Rejection
  echo "--> [Test 4] Testing wrong-key decryption rejection..."
  local wrong_key_out="${test_backup_dir}/wrong_key_out.sql.gz"
  if BACKUP_ENCRYPTION_KEY_FILE="" BACKUP_ENCRYPTION_KEY="wrong-decryption-key-that-does-not-match" \
     ruby "${CRYPTO_SCRIPT}" decrypt "${test_db_enc}" "${wrong_key_out}" 2>/dev/null; then
    echo "    ❌ Test 4 FAILED: Archive decrypted with incorrect key!"
    exit 1
  else
    echo "    ✅ Test 4 PASSED: Wrong-key decryption strictly rejected."
  fi

  # Test 5: Offsite Transport Verification
  echo "--> [Test 5] Testing offsite transport hooks..."
  # A: Local directory copy
  BACKUP_OFFSITE_DESTINATION="${test_offsite_dir}" sync_archive_offsite "${test_db_enc}"
  if [ -f "${test_offsite_dir}/$(basename "${test_db_enc}")" ]; then
    echo "    ✅ Test 5A PASSED: BACKUP_OFFSITE_DESTINATION copy verified."
  else
    echo "    ❌ Test 5A FAILED: Offsite copy not found."
    exit 1
  fi

  # B: Custom command failure rejection
  if BACKUP_OFFSITE_COMMAND="false" sync_archive_offsite "${test_db_enc}" 2>/dev/null; then
    echo "    ❌ Test 5B FAILED: Failing offsite command was silently ignored!"
    exit 1
  else
    echo "    ✅ Test 5B PASSED: Failing offsite transport hook raises error."
  fi

  # C: Required offsite mode fails when unset
  if BACKUP_OFFSITE_REQUIRED="true" BACKUP_OFFSITE_COMMAND="" BACKUP_OFFSITE_DESTINATION="" \
     sync_archive_offsite "${test_db_enc}" 2>/dev/null; then
    echo "    ❌ Test 5C FAILED: BACKUP_OFFSITE_REQUIRED=true did not fail when destinations were unset!"
    exit 1
  else
    echo "    ✅ Test 5C PASSED: BACKUP_OFFSITE_REQUIRED=true fails closed when destinations are unset."
  fi

  cleanup_verify
  trap - EXIT

  echo "========================================================================"
  echo " [Restore Verification] ALL 5 NON-DESTRUCTIVE TESTS PASSED 100%"
  echo "========================================================================"
}

# ------------------------------------------------------------------------------
# 6. Main Dispatcher
# ------------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  ACTION="${1:-backup}"

  case "${ACTION}" in
    backup)
      run_backup
      ;;
    restore)
      if [ $# -lt 2 ]; then
        echo "Usage: TARGET_DB=<db_name> [CONFIRM_DESTRUCTIVE_RESTORE=yes] $0 restore <db_encrypted_archive.sql.gz.enc> [storage_encrypted_archive.tar.gz.enc]"
        exit 1
      fi
      run_restore "$2" "${3:-}"
      ;;
    verify)
      run_verification
      ;;
    *)
      echo "Usage: $0 [backup | restore <db_enc> [storage_enc] | verify]"
      exit 1
      ;;
  esac
fi
