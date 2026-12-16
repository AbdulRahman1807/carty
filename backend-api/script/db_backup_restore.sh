#!/usr/bin/env bash
# ==============================================================================
# Carty Production Database & Active Storage Backup, Authenticated Encryption,
# Offsite Transport, Retention, & Safe Restore (OPS-05)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CRYPTO_SCRIPT="${SCRIPT_DIR}/backup_crypto.rb"
S3_PROVIDER_SCRIPT="${SCRIPT_DIR}/s3_storage_provider.rb"
MANIFEST_SCRIPT="${SCRIPT_DIR}/backup_manifest.rb"
NOTIFIER_SCRIPT="${SCRIPT_DIR}/backup_notifier.rb"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"

# ------------------------------------------------------------------------------
# 1. Database & Storage Configuration Resolution
# ------------------------------------------------------------------------------
# Resolve database parameters from DATABASE_URL if available
if [ -n "${DATABASE_URL:-}" ]; then
  eval "$(ruby -e '
    require "uri"
    require "shellwords"
    begin
      u = URI.parse(ENV["DATABASE_URL"])
      # Percent-decoded, as Rails reads them, and quoted so the shell takes each value literally
      # (a password with "$" or a quote in it must not be expanded).
      show = ->(name, value) { puts "#{name}=#{Shellwords.escape(URI::DEFAULT_PARSER.unescape(value.to_s))}" unless value.to_s.empty? }
      show.call("RESOLVED_DB_HOST", u.host)
      show.call("RESOLVED_DB_PORT", u.port)
      show.call("RESOLVED_DB_USER", u.user)
      show.call("RESOLVED_DB_PASSWORD", u.password)
      show.call("RESOLVED_DB_NAME", (u.path || "")[1..-1])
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
elif [ -n "${DB_NAME:-}" ]; then
  DB_NAME="${DB_NAME}"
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

# Path resolution helpers: canonicalization and directory overlap prevention
resolve_canonical_path() {
  local p="$1"
  # GNU realpath (the Debian images and CI runners): one process, where starting Ruby costs about
  # 0.2 s and a restore resolves dozens of paths. -L collapses ".." before resolving symlinks, as
  # Pathname#expand_path does; -m allows parts that don't exist yet. A dangling symlink resolves to
  # its target, where writes through it would land. BSD and busybox realpath reject these flags
  # and fall through to Ruby.
  if realpath -L -m "${p}" 2>/dev/null; then
    return 0
  fi
  ruby -e '
    require "pathname"
    p = ARGV[0]
    pn = Pathname.new(p).expand_path
    if pn.exist?
      puts pn.realpath.to_s
    else
      curr = pn
      unresolved = []
      while !curr.exist? && curr.parent != curr
        unresolved.unshift(curr.basename.to_s)
        curr = curr.parent
      end
      if curr.exist?
        puts File.join(curr.realpath.to_s, *unresolved)
      else
        puts pn.cleanpath.to_s
      end
    end
  ' "${p}" 2>/dev/null || {
    python3 -c "import os, sys; print(os.path.realpath(sys.argv[1]))" "${p}" 2>/dev/null || \
    realpath -m "${p}" 2>/dev/null || \
    echo "${p}"
  }
}

paths_overlap() {
  local p1="$1"
  local p2="$2"
  [ -z "${p1}" ] || [ -z "${p2}" ] && return 1

  local canon1 canon2
  canon1="$(resolve_canonical_path "${p1}")"
  canon2="$(resolve_canonical_path "${p2}")"

  canon1="${canon1%/}"
  canon2="${canon2%/}"

  if [ "${canon1}" = "${canon2}" ]; then
    return 0
  fi
  if [[ "${canon2}" == "${canon1}"/* ]]; then
    return 0
  fi
  if [[ "${canon1}" == "${canon2}"/* ]]; then
    return 0
  fi

  return 1
}

# ------------------------------------------------------------------------------
# Helper: Validate and Canonicalize User-Supplied Archive Paths (FIND-ADV-03)
# ------------------------------------------------------------------------------
validate_archive_input() {
  local path="$1"
  local label="$2"
  local requirement="${3:-mandatory}" # "mandatory" or "optional"
  local target_storage="${4:-}"

  if [ -z "${path}" ]; then
    if [ "${requirement}" = "mandatory" ]; then
      echo "❌ ERROR: ${label} path was not specified." >&2
      return 1
    fi
    return 0
  fi

  # 1. Existence check (distinguishing missing file)
  if [ ! -e "${path}" ]; then
    echo "❌ ERROR: ${label} not found: ${path}" >&2
    return 1
  fi

  # 2. Reject directory where regular file is required
  if [ -d "${path}" ]; then
    echo "❌ ERROR: ${label} path is a directory, not a regular file: '${path}'" >&2
    return 1
  fi

  # 3. Reject special files (FIFO, socket, block/character device)
  if [ -p "${path}" ] || [ -S "${path}" ] || [ -b "${path}" ] || [ -c "${path}" ] || [ ! -f "${path}" ]; then
    echo "❌ ERROR: ${label} path is not a regular file (special file prohibited): '${path}'" >&2
    return 1
  fi

  # 4. Canonical resolution (resolves symlinks, .., trailing slashes)
  local canon
  canon="$(resolve_canonical_path "${path}")"
  canon="${canon%/}"

  if [ -z "${canon}" ]; then
    echo "❌ ERROR: Failed to resolve canonical path for ${label}: '${path}'" >&2
    return 1
  fi
  if [ ! -e "${canon}" ]; then
    echo "❌ ERROR: Resolved canonical target for ${label} does not exist: '${canon}'" >&2
    return 1
  fi
  if [ -d "${canon}" ]; then
    echo "❌ ERROR: Resolved canonical target for ${label} is a directory, not a regular file: '${canon}'" >&2
    return 1
  fi
  if [ -p "${canon}" ] || [ -S "${canon}" ] || [ -b "${canon}" ] || [ -c "${canon}" ] || [ ! -f "${canon}" ]; then
    echo "❌ ERROR: Resolved canonical target for ${label} is not a regular file (special file prohibited): '${canon}'" >&2
    return 1
  fi

  # 5. Overlap with TARGET_STORAGE_DIR in either direction (FIND-ADV-03)
  if [ -n "${target_storage}" ]; then
    local canon_storage
    canon_storage="$(resolve_canonical_path "${target_storage}")"
    canon_storage="${canon_storage%/}"

    if paths_overlap "${canon}" "${canon_storage}" || paths_overlap "${path}" "${target_storage}"; then
      echo "❌ CRITICAL SAFETY ERROR: ${label} path '${path}' overlaps TARGET_STORAGE_DIR '${target_storage}'!" >&2
      echo "       Refusing restore because storage quarantine or promotion would destroy the source archive." >&2
      return 1
    fi

    # Also check potential staging and rollback storage paths
    if [[ "${canon}" == "${canon_storage}_staging_"* ]] || [[ "${canon}" == "${canon_storage}_prerestore_"* ]] || \
       [[ "${canon}" == "${canon_storage}/.staging_"* ]] || [[ "${canon}" == "${canon_storage}/.prerestore_"* ]] || \
       [[ "${path}" == "${target_storage}_staging_"* ]] || [[ "${path}" == "${target_storage}_prerestore_"* ]] || \
       [[ "${path}" == "${target_storage}/.staging_"* ]] || [[ "${path}" == "${target_storage}/.prerestore_"* ]]; then
      echo "❌ CRITICAL SAFETY ERROR: ${label} path '${path}' overlaps quarantine or staging storage path!" >&2
      echo "       Refusing restore because storage cutover would destroy the source archive." >&2
      return 1
    fi
  fi

  if [ -n "${STORAGE_DIR:-}" ] && [ "${STORAGE_DIR}" != "${target_storage}" ]; then
    local canon_live_storage
    canon_live_storage="$(resolve_canonical_path "${STORAGE_DIR}")"
    canon_live_storage="${canon_live_storage%/}"

    if paths_overlap "${canon}" "${canon_live_storage}" || paths_overlap "${path}" "${STORAGE_DIR}"; then
      echo "❌ CRITICAL SAFETY ERROR: ${label} path '${path}' overlaps STORAGE_DIR '${STORAGE_DIR}'!" >&2
      echo "       Refusing restore because storage operations would destroy the source archive." >&2
      return 1
    fi

    if [[ "${canon}" == "${canon_live_storage}_staging_"* ]] || [[ "${canon}" == "${canon_live_storage}_prerestore_"* ]] || \
       [[ "${canon}" == "${canon_live_storage}/.staging_"* ]] || [[ "${canon}" == "${canon_live_storage}/.prerestore_"* ]] || \
       [[ "${path}" == "${STORAGE_DIR}_staging_"* ]] || [[ "${path}" == "${STORAGE_DIR}_prerestore_"* ]] || \
       [[ "${path}" == "${STORAGE_DIR}/.staging_"* ]] || [[ "${path}" == "${STORAGE_DIR}/.prerestore_"* ]]; then
      echo "❌ CRITICAL SAFETY ERROR: ${label} path '${path}' overlaps quarantine or staging storage path!" >&2
      echo "       Refusing restore because storage cutover would destroy the source archive." >&2
      return 1
    fi
  fi

  # 6. Overlap with protected state, lock, and temporary restore paths in BACKUP_DIR
  local canon_backup
  canon_backup="$(resolve_canonical_path "${BACKUP_DIR}")"
  canon_backup="${canon_backup%/}"

  if paths_overlap "${canon}" "${canon_backup}" || paths_overlap "${path}" "${BACKUP_DIR}"; then
    local base_canon base_path
    base_canon="$(basename "${canon}")"
    base_path="$(basename "${path}")"
    if [[ "${base_canon}" =~ ^(\.restore_cutover_|tmp_restore_|\.staging_) ]] || \
       [[ "${base_path}" =~ ^(\.restore_cutover_|tmp_restore_|\.staging_) ]]; then
      echo "❌ CRITICAL SAFETY ERROR: ${label} path '${path}' overlaps protected state, lock, or temporary restore paths in '${BACKUP_DIR}'!" >&2
      return 1
    fi
  fi

  return 0
}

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

# Backup directory resolution (Strictly isolated from Active Storage directory)
if [ -n "${BACKUP_DIR:-}" ]; then
  BACKUP_DIR="${BACKUP_DIR}"
elif [ -d "/rails/backups" ] || [ -d "/rails" ]; then
  BACKUP_DIR="/rails/backups"
elif [ -d "${SCRIPT_DIR}/../backups" ]; then
  BACKUP_DIR="${SCRIPT_DIR}/../backups"
else
  BACKUP_DIR="${SCRIPT_DIR}/../backups"
fi

# Strict safety invariant: BACKUP_DIR must never be inside STORAGE_DIR or vice-versa
if paths_overlap "${STORAGE_DIR}" "${BACKUP_DIR}"; then
  echo "❌ CRITICAL SAFETY GUARD: Storage directory '${STORAGE_DIR}' and backup directory '${BACKUP_DIR}' overlap!" >&2
  echo "       Backup archives must never be nested inside the storage directory or vice-versa." >&2
  echo "       Please configure BACKUP_DIR outside STORAGE_DIR (e.g. /rails/backups or ../backups)." >&2
  return 1 2>/dev/null || exit 1
fi

RETENTION_DAYS="${RETENTION_DAYS:-7}"
TEST_RESTORE_DB="${TEST_RESTORE_DB:-ecommerce_restore_verify}"
BACKUP_MODE="${BACKUP_MODE:-online}"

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
# Helper: Notification Dispatcher
# ------------------------------------------------------------------------------
send_notification() {
  local status="$1"
  local message="$2"
  local details="${3:-{}}"
  ruby "${NOTIFIER_SCRIPT}" "${status}" "${message}" "${details}" || true
}

# ------------------------------------------------------------------------------
# Helper: Offsite Transport Function (S3 SDK & Custom Commands)
# ------------------------------------------------------------------------------
sync_archive_offsite() {
  local archive_path="$1"
  local filename
  filename="$(basename "${archive_path}")"

  echo "--> Processing offsite transport for: ${filename}"

  # 1. Custom command hook (e.g. custom transport script or rclone)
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

  # 2. Documented S3 storage destination via maintained AWS SDK provider
  if [[ "${BACKUP_OFFSITE_DESTINATION:-}" =~ ^s3:// ]] || [ -n "${AWS_S3_BUCKET:-}" ]; then
    echo "    Uploading to S3 destination via S3StorageProvider (${filename})..."
    if ruby "${S3_PROVIDER_SCRIPT}" upload "${archive_path}"; then
      echo "    ✅ S3 offsite transport succeeded."
      return 0
    else
      echo "    ❌ ERROR: S3StorageProvider upload failed for ${filename}!" >&2
      return 1
    fi
  fi

  # 3. Documented storage destination directory (NFS, local mount, or vault)
  if [ -n "${BACKUP_OFFSITE_DESTINATION:-}" ]; then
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

  # 4. Neither offsite command nor destination is configured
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
# 3. Action: Perform Paired Backup (with Manifest, Consistency, & Offsite Sync)
# ------------------------------------------------------------------------------
# Prefix of the storage snapshot directory a backup makes inside STORAGE_DIR (see run_backup).
STORAGE_SNAPSHOT_PREFIX=".carty_backup_snapshot_"

# Hardlinks every entry of the storage directory into the snapshot directory, which must be inside
# it: a hardlink can't cross filesystems, and the backups volume is a different mount. Snapshot
# directories (this one, or one a killed backup left) are skipped. An entry that can't be
# hardlinked is copied instead, with a warning: the backup still completes.
take_storage_snapshot() {
  local source_dir="$1" snapshot_dir="$2" entry name
  for entry in "${source_dir}"/* "${source_dir}"/.[!.]* "${source_dir}"/..?*; do
    [ -e "${entry}" ] || [ -L "${entry}" ] || continue
    name="$(basename "${entry}")"
    case "${name}" in "${STORAGE_SNAPSHOT_PREFIX}"*) continue ;; esac
    if ! cp -al "${entry}" "${snapshot_dir}/" 2>/dev/null; then
      echo "    [WARNING] Could not hardlink ${name} into the snapshot; copying it instead (slower, uses more disk)." >&2
      cp -a "${entry}" "${snapshot_dir}/"
    fi
  done
}

run_backup() {
  local timestamp
  timestamp="$(date +"%Y%m%d_%H%M%S")"

  # Final archive paths
  local db_enc="${BACKUP_DIR}/carty_backup_${timestamp}.sql.gz.enc"
  local storage_enc="${BACKUP_DIR}/carty_storage_${timestamp}.tar.gz.enc"
  local manifest_enc="${BACKUP_DIR}/carty_manifest_${timestamp}.json.enc"

  # Temporary staging files
  local staging_prefix="${BACKUP_DIR}/.staging_${timestamp}_$$"
  local db_dump_tmp="${staging_prefix}.db.sql.gz"
  local db_enc_tmp="${staging_prefix}.db.sql.gz.enc"
  local storage_dump_tmp="${staging_prefix}.storage.tar.gz"
  local storage_enc_tmp="${staging_prefix}.storage.tar.gz.enc"
  local manifest_tmp_json="${staging_prefix}.manifest.json"
  local manifest_enc_tmp="${staging_prefix}.manifest.json.enc"
  local meta_tmp_json="${staging_prefix}.meta.json"
  # Inside the storage directory, on its filesystem, so uploads can be hardlinked into it.
  local storage_snapshot_dir="${STORAGE_DIR}/${STORAGE_SNAPSHOT_PREFIX}${timestamp}_$$"

  echo "========================================================================"
  echo " [Carty Paired Backup] Starting snapshot at ${timestamp}"
  echo " Backup Mode:           ${BACKUP_MODE}"
  echo " Database Target:       ${DB_NAME} (${DB_HOST}:${DB_PORT})"
  echo " Storage Source:        ${STORAGE_DIR}"
  echo " Destination Directory: ${BACKUP_DIR}"
  echo " Authenticated Cipher:  AES-256-GCM"
  echo "========================================================================"

  if [ "${BACKUP_MODE}" = "online" ]; then
    echo "--> [NOTICE] Backup mode is 'online'. Active Storage hardlinks freeze directory"
    echo "             structure, but shared disk inodes mean concurrent in-flight writes"
    echo "             may alter files during archiving. For strict mathematical consistency,"
    echo "             set BACKUP_MODE=quiesced and pause ingress or drain background workers."
  fi

  # Acquire mutual exclusion lock on target database to prevent concurrent backup/restore conflicts
  acquire_cutover_lock "${DB_NAME}" || exit 1

  # Cleanup trap on failure: terminate background exporter, release lock, and remove partial staging files
  local psql_pid=""
  local fifo=""
  local snap_out=""
  # Set once a failure has been reported by name, so the trap doesn't report it a second time.
  local failure_reported=""

  cleanup_backup_failure() {
    local exit_code=$?
    if [ -n "${fifo:-}" ] && [ -p "${fifo}" ]; then
      exec 3>&- 2>/dev/null || true
    fi
    if [ -n "${psql_pid:-}" ] && kill -0 "${psql_pid}" 2>/dev/null; then
      kill -TERM "${psql_pid}" 2>/dev/null || true
      wait "${psql_pid}" 2>/dev/null || true
    fi
    rm -f "${db_dump_tmp}" "${db_enc_tmp}" "${storage_dump_tmp}" "${storage_enc_tmp}"
    rm -f "${manifest_tmp_json}" "${manifest_enc_tmp}" "${meta_tmp_json}"
    rm -f "${fifo}" "${snap_out}"
    rm -rf "${storage_snapshot_dir}"

    release_cutover_lock "${DB_NAME}"

    if [ ${exit_code} -ne 0 ] && [ -z "${failure_reported:-}" ]; then
      send_notification failure "Backup operation failed at ${timestamp} (exit code ${exit_code})" \
        "{\"timestamp\":\"${timestamp}\",\"stage\":\"staging_or_transport\",\"error_code\":${exit_code}}"
    fi
  }
  trap cleanup_backup_failure EXIT
  trap 'cleanup_backup_failure; exit 130' INT
  trap 'cleanup_backup_failure; exit 143' TERM

  mkdir -p "${STORAGE_DIR}"
  # A backup killed outright (a crash, kill -9) leaves its snapshot behind, holding the space of
  # uploads deleted since. Backups run one at a time (the lock above), so any snapshot here is stale.
  find "${STORAGE_DIR}" -mindepth 1 -maxdepth 1 -type d -name "${STORAGE_SNAPSHOT_PREFIX}*" -exec rm -rf {} +
  mkdir -p "${storage_snapshot_dir}"

  fifo="${staging_prefix}.fifo"
  snap_out="${staging_prefix}.snap_out"
  mkfifo "${fifo}"

  # --- Step A: Export PostgreSQL Snapshot with Managed Lifetime ---
  echo "--> [1/5] Establishing point-in-time PostgreSQL snapshot..."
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

  # Capture database table count and latest schema migration
  local table_count latest_migration
  table_count="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -t -A -c \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema='public';" 2>/dev/null || echo "0")"
  latest_migration="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -t -A -c \
    "SELECT version FROM schema_migrations ORDER BY version DESC LIMIT 1;" 2>/dev/null || echo "unknown")"

  # Take hardlink snapshot of storage directory while snapshot is active
  echo "--> Freezing Active Storage directory snapshot via hardlinks..."
  take_storage_snapshot "${STORAGE_DIR}" "${storage_snapshot_dir}"

  # --- Step B: PostgreSQL Compressed Dump using the live exported snapshot ---
  echo "--> [2/5] Exporting PostgreSQL dump with gzip compression using snapshot ${snapshot_id}..."
  pg_dump -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" \
    --snapshot="${snapshot_id}" --format=custom --no-owner --no-privileges --compress=9 \
    -f "${db_dump_tmp}"
  chmod 600 "${db_dump_tmp}"

  # Now that pg_dump has successfully completed, commit and close the exporting session
  echo "COMMIT;" >&3
  exec 3>&-
  wait "${psql_pid}" 2>/dev/null || true
  psql_pid=""
  rm -f "${fifo}" "${snap_out}"
  echo "    Exporting transaction committed and session closed."

  echo "--> Encrypting database dump with AES-256-GCM..."
  ruby "${CRYPTO_SCRIPT}" encrypt "${db_dump_tmp}" "${db_enc_tmp}"
  chmod 600 "${db_enc_tmp}"

  # --- Step C: Active Storage Files Archive ---
  echo "--> [3/5] Archiving Active Storage attachments from frozen snapshot..."
  rm -rf "${storage_snapshot_dir}/backups"
  local file_count
  file_count="$(find "${storage_snapshot_dir}" -type f 2>/dev/null | wc -l || echo "0")"

  # A failed archive fails the backup: an empty one in its place would pass for a good backup.
  tar --exclude="*.tmp*" -czf "${storage_dump_tmp}" -C "${storage_snapshot_dir}" .
  rm -rf "${storage_snapshot_dir}"
  chmod 600 "${storage_dump_tmp}"

  echo "--> Encrypting Active Storage archive with AES-256-GCM..."
  ruby "${CRYPTO_SCRIPT}" encrypt "${storage_dump_tmp}" "${storage_enc_tmp}"
  chmod 600 "${storage_enc_tmp}"

  # --- Step D: Cryptographic Manifest Generation & Authenticated Encryption ---
  echo "--> [4/5] Generating cryptographic backup manifest and checksums..."
  cat <<EOF > "${meta_tmp_json}"
{
  "timestamp": "${timestamp}",
  "database_filename": "$(basename "${db_enc}")",
  "storage_filename": "$(basename "${storage_enc}")",
  "consistency_mode": "${BACKUP_MODE}",
  "store_slug": "${STORE_SLUG:-carty}",
  "table_count": ${table_count},
  "latest_migration": "${latest_migration}",
  "file_count": ${file_count}
}
EOF

  ruby "${MANIFEST_SCRIPT}" generate "${manifest_tmp_json}" \
    "${db_dump_tmp}" "${db_enc_tmp}" \
    "${storage_dump_tmp}" "${storage_enc_tmp}" \
    "${meta_tmp_json}"

  # Plaintext archives are no longer needed now that manifest checksums are recorded
  rm -f "${db_dump_tmp}" "${storage_dump_tmp}" "${meta_tmp_json}"

  echo "--> Encrypting backup manifest with AES-256-GCM..."
  ruby "${CRYPTO_SCRIPT}" encrypt "${manifest_tmp_json}" "${manifest_enc_tmp}"
  rm -f "${manifest_tmp_json}"
  chmod 600 "${manifest_enc_tmp}"

  # --- Step E: Atomic Promotion to Final Archives ---
  if [ ! -f "${db_enc_tmp}" ] || [ ! -f "${storage_enc_tmp}" ] || [ ! -f "${manifest_enc_tmp}" ]; then
    echo "❌ ERROR: One or more archives failed to generate. Aborting backup without promoting partial files." >&2
    exit 1
  fi

  mv "${db_enc_tmp}" "${db_enc}"
  mv "${storage_enc_tmp}" "${storage_enc}"
  mv "${manifest_enc_tmp}" "${manifest_enc}"

  # The failure trap stays on through offsite transport and retention: it releases the lock, and
  # without it a failure there (an offsite copy that fails) left the lock behind.

  local db_size storage_size manifest_size
  db_size="$(ls -lh "${db_enc}" | awk '{print $5}')"
  storage_size="$(ls -lh "${storage_enc}" | awk '{print $5}')"
  manifest_size="$(ls -lh "${manifest_enc}" | awk '{print $5}')"
  echo "    ✅ Database archive: ${db_enc} (${db_size})"
  echo "    ✅ Storage archive:  ${storage_enc} (${storage_size})"
  echo "    ✅ Manifest archive: ${manifest_enc} (${manifest_size})"

  # --- Step F: Offsite Transport ---
  echo "--> [5/5] Initiating offsite replication for point-in-time snapshot..."
  if ! sync_archive_offsite "${db_enc}" || ! sync_archive_offsite "${storage_enc}" || ! sync_archive_offsite "${manifest_enc}"; then
    echo "❌ ERROR: Offsite replication failed! Local archives exist, but offsite backup FAILED." >&2
    send_notification failure "Offsite replication failed for snapshot ${timestamp}" \
      "{\"timestamp\":\"${timestamp}\",\"error\":\"offsite_transport_failed\"}"
    failure_reported=1
    exit 1
  fi

  # --- Step G: Retention Policy & Operational Hygiene ---
  echo "--> Applying local retention policy (Keeping last ${RETENTION_DAYS} days)..."
  local latest_db_archive=""
  latest_db_archive="$(find "${BACKUP_DIR}" -maxdepth 1 -name "carty_backup_*.sql.gz.enc" 2>/dev/null | sort | tail -n 1 || true)"

  if [ -n "${latest_db_archive}" ]; then
    local old_db_backups
    old_db_backups="$(find "${BACKUP_DIR}" -maxdepth 1 -name "carty_backup_*.sql.gz.enc" -mtime "+${RETENTION_DAYS}" 2>/dev/null || true)"
    for old_db in ${old_db_backups}; do
      if [ "${old_db}" = "${latest_db_archive}" ]; then
        echo "    Preserving latest backup archive '${old_db}' to prevent zero-backup state."
        continue
      fi
      local old_ts
      old_ts="$(basename "${old_db}" | sed -E 's/carty_backup_([0-9]{8}_[0-9]{6})\.sql\.gz\.enc/\1/')"
      rm -f "${old_db}"
      if [ -n "${old_ts}" ]; then
        rm -f "${BACKUP_DIR}/carty_storage_${old_ts}.tar.gz.enc"
        rm -f "${BACKUP_DIR}/carty_manifest_${old_ts}.json.enc"
      fi
    done
  fi

  # Clean stale temporary files older than 24 hours (crashed/aborted runs)
  find "${BACKUP_DIR}" -maxdepth 1 -name ".staging_*" -mtime +1 -exec rm -rf {} + 2>/dev/null || true
  find "${BACKUP_DIR}" -maxdepth 1 -name "tmp_restore_*" -mtime +1 -exec rm -f {} + 2>/dev/null || true
  find "${BACKUP_DIR}" -maxdepth 1 -name ".restore_cutover_*.state.tmp.*" -mtime +1 -exec rm -f {} + 2>/dev/null || true
  echo "✅ Local retention complete."

  # --- Step H: Success Notification ---
  send_notification success "Carty backup ${timestamp} completed and replicated offsite" \
    "{\"timestamp\":\"${timestamp}\",\"database\":\"$(basename "${db_enc}")\",\"storage\":\"$(basename "${storage_enc}")\",\"manifest\":\"$(basename "${manifest_enc}")\",\"mode\":\"${BACKUP_MODE}\"}"

  release_cutover_lock "${DB_NAME}"
  trap - EXIT INT TERM

  echo "========================================================================"
  echo " [Carty Paired Backup] Point-in-time snapshot ${timestamp} COMPLETED"
  echo "   - Database: ${db_enc}"
  echo "   - Storage:  ${storage_enc}"
  echo "   - Manifest: ${manifest_enc}"
  echo "========================================================================"
}

# ------------------------------------------------------------------------------
# Concurrency Control: Mutual Exclusion Locks
# ------------------------------------------------------------------------------
CUTOVER_LOCK_FD=200
ACTIVE_CUTOVER_LOCK_TYPE=""
ACTIVE_CUTOVER_LOCK_TARGET=""

# Whether a lock's holder is still running. `kill -0` alone also fails for another user's
# process, which would make its live lock look stale.
process_running() {
  kill -0 "$1" 2>/dev/null || [ -d "/proc/$1" ] || ps -p "$1" >/dev/null 2>&1
}

acquire_cutover_lock() {
  local tgt="$1"
  local lock_file="${BACKUP_DIR}/.restore_cutover_${tgt}.lock"
  local lock_dir="${BACKUP_DIR}/.restore_cutover_${tgt}.lock_d"

  if command -v flock >/dev/null 2>&1; then
    eval "exec ${CUTOVER_LOCK_FD}>\"${lock_file}\""
    if ! flock -n "${CUTOVER_LOCK_FD}"; then
      local holder_pid
      holder_pid="$(cat "${lock_file}" 2>/dev/null || echo "unknown")"
      echo "❌ ERROR: Concurrency lock failed: Another restore or rollback operation is currently active for target '${tgt}' (PID ${holder_pid})." >&2
      return 1
    fi
    echo "$$" >&"${CUTOVER_LOCK_FD}"
    ACTIVE_CUTOVER_LOCK_TYPE="flock"
    ACTIVE_CUTOVER_LOCK_TARGET="${lock_file}"
    return 0
  elif [ -f "${lock_file}" ] && command -v python3 >/dev/null 2>&1; then
    if ! python3 -c "import fcntl, sys; f = open(sys.argv[1], 'r+'); fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)" "${lock_file}" 2>/dev/null; then
      local holder_pid
      holder_pid="$(cat "${lock_file}" 2>/dev/null || echo "unknown")"
      echo "❌ ERROR: Concurrency lock failed: Another restore or rollback operation is currently active for target '${tgt}' (PID ${holder_pid})." >&2
      return 1
    fi
  fi

  # Fallback for systems without flock (e.g. macOS developer environments)
  local max_wait=3
  local waited=0
  while [ "${waited}" -lt "${max_wait}" ]; do
    if mkdir "${lock_dir}" 2>/dev/null; then
      echo "$$" > "${lock_dir}/pid"
      date -u +"%Y-%m-%dT%H:%M:%SZ" > "${lock_dir}/timestamp"
      ACTIVE_CUTOVER_LOCK_TYPE="mkdir"
      ACTIVE_CUTOVER_LOCK_TARGET="${lock_dir}"
      return 0
    fi

    # Check for stale lock
    local lock_pid=""
    if [ -f "${lock_dir}/pid" ]; then
      lock_pid="$(cat "${lock_dir}/pid" 2>/dev/null || true)"
    fi
    if [ -n "${lock_pid}" ] && ! process_running "${lock_pid}"; then
      echo "⚠️ Stale restore lock detected for '${tgt}' (PID ${lock_pid} not running). Reclaiming lock..." >&2
      rm -rf "${lock_dir}"
      continue
    fi

    sleep 1
    waited=$((waited + 1))
  done

  local current_pid
  current_pid="$(cat "${lock_dir}/pid" 2>/dev/null || echo "unknown")"
  echo "❌ ERROR: Concurrency lock failed: Another restore or rollback operation is currently active for target '${tgt}' (PID ${current_pid})." >&2
  return 1
}

release_cutover_lock() {
  local tgt="${1:-}"
  if [ "${ACTIVE_CUTOVER_LOCK_TYPE:-}" = "flock" ]; then
    flock -u "${CUTOVER_LOCK_FD}" 2>/dev/null || true
    eval "exec ${CUTOVER_LOCK_FD}>&-" 2>/dev/null || true
    # Retain the 0-byte flock file to prevent unlinked inode race conditions
    ACTIVE_CUTOVER_LOCK_TYPE=""
    ACTIVE_CUTOVER_LOCK_TARGET=""
  elif [ "${ACTIVE_CUTOVER_LOCK_TYPE:-}" = "mkdir" ]; then
    if [ -n "${ACTIVE_CUTOVER_LOCK_TARGET:-}" ] && [ -d "${ACTIVE_CUTOVER_LOCK_TARGET}" ]; then
      rm -rf "${ACTIVE_CUTOVER_LOCK_TARGET}" 2>/dev/null || true
    fi
    ACTIVE_CUTOVER_LOCK_TYPE=""
    ACTIVE_CUTOVER_LOCK_TARGET=""
  fi
}

# ------------------------------------------------------------------------------
# Helper: Validate PostgreSQL Database Identifier
# ------------------------------------------------------------------------------
validate_db_name() {
  local name="${1:-}"
  if [ -z "${name}" ]; then
    return 1
  fi
  if ! [[ "${name}" =~ ^[a-zA-Z0-9_]+$ ]]; then
    return 1
  fi
  if [[ "${name}" =~ ^(postgres|template0|template1)$ ]]; then
    return 1
  fi
  return 0
}

# ------------------------------------------------------------------------------
# Helper: Parse and Strictly Validate Cutover State File
# ------------------------------------------------------------------------------
validate_and_parse_state_file() {
  local sf="${1:-}"
  if [ -z "${sf}" ] || [ ! -f "${sf}" ] || [ ! -r "${sf}" ]; then
    echo "❌ ERROR: State file does not exist or is not readable: '${sf}'" >&2
    return 1
  fi

  local file_size
  file_size="$(wc -c < "${sf}" 2>/dev/null | tr -d ' ' || echo "0")"
  if [ "${file_size:-0}" -lt 30 ]; then
    echo "❌ ERROR: State file is empty or corrupted (< 30 bytes): ${sf}" >&2
    return 1
  fi

  PARSED_VERSION=""
  PARSED_STATE=""
  PARSED_TARGET_DB=""
  PARSED_TARGET_STORAGE=""
  PARSED_STAGING_DB=""
  PARSED_STAGING_DB_OID="NONE"
  PARSED_STAGING_STORAGE=""
  PARSED_ROLLBACK_DB=""
  PARSED_ROLLBACK_DB_OID="NONE"
  PARSED_ROLLBACK_STORAGE=""
  PARSED_TARGET_DB_EXISTS=""
  PARSED_TARGET_STORAGE_EXISTS=""
  PARSED_TARGET_STORAGE_IS_MOUNTPOINT="0"
  PARSED_TIMESTAMP=""
  PARSED_PID=""

  local seen_keys=""
  local key val
  while IFS='=' read -r key val || [ -n "${key}" ]; do
    key="$(echo "${key}" | tr -d '\r\n ')"
    [ -z "${key}" ] && continue

    if grep -qw "${key}" <<< "${seen_keys}"; then
      echo "❌ ERROR: Duplicate key '${key}' detected in state file: ${sf}" >&2
      return 1
    fi
    seen_keys="${seen_keys} ${key}"

    val="$(echo "${val}" | tr -d '\r\n')"
    case "${key}" in
      VERSION) PARSED_VERSION="${val}" ;;
      STATE) PARSED_STATE="${val}" ;;
      TARGET_DB) PARSED_TARGET_DB="${val}" ;;
      TARGET_STORAGE) PARSED_TARGET_STORAGE="${val}" ;;
      STAGING_DB) PARSED_STAGING_DB="${val}" ;;
      STAGING_DB_OID) PARSED_STAGING_DB_OID="${val}" ;;
      STAGING_STORAGE) PARSED_STAGING_STORAGE="${val}" ;;
      ROLLBACK_DB) PARSED_ROLLBACK_DB="${val}" ;;
      ROLLBACK_DB_OID) PARSED_ROLLBACK_DB_OID="${val}" ;;
      ROLLBACK_STORAGE) PARSED_ROLLBACK_STORAGE="${val}" ;;
      TARGET_DB_EXISTS) PARSED_TARGET_DB_EXISTS="${val}" ;;
      TARGET_STORAGE_EXISTS) PARSED_TARGET_STORAGE_EXISTS="${val}" ;;
      TARGET_STORAGE_IS_MOUNTPOINT) PARSED_TARGET_STORAGE_IS_MOUNTPOINT="${val}" ;;
      TIMESTAMP) PARSED_TIMESTAMP="${val}" ;;
      PID) PARSED_PID="${val}" ;;
      *)
        echo "❌ ERROR: Unknown key '${key}' in state file: ${sf}" >&2
        return 1
        ;;
    esac
  done < "${sf}"

  # Validate mandatory fields
  if [ -z "${PARSED_STATE}" ] || [ -z "${PARSED_TARGET_DB}" ] || [ -z "${PARSED_STAGING_DB}" ] || \
     [ -z "${PARSED_ROLLBACK_DB}" ] || \
     [ -z "${PARSED_TARGET_DB_EXISTS}" ] || [ -z "${PARSED_TARGET_STORAGE_EXISTS}" ]; then
    echo "❌ ERROR: State file missing mandatory fields in: ${sf}" >&2
    return 1
  fi

  # Validate version
  if [ -n "${PARSED_VERSION}" ] && [ "${PARSED_VERSION}" != "1" ] && [ "${PARSED_VERSION}" != "1.0" ] && [ "${PARSED_VERSION}" != "1.1" ]; then
    echo "❌ ERROR: Unsupported state file VERSION '${PARSED_VERSION}' in: ${sf}" >&2
    return 1
  fi

  # Validate OID format if present
  if [ -n "${PARSED_STAGING_DB_OID}" ] && [ "${PARSED_STAGING_DB_OID}" != "NONE" ]; then
    if [[ ! "${PARSED_STAGING_DB_OID}" =~ ^[0-9]+$ ]]; then
      echo "❌ ERROR: Invalid STAGING_DB_OID in state file: '${PARSED_STAGING_DB_OID}'" >&2
      return 1
    fi
  fi
  if [ -n "${PARSED_ROLLBACK_DB_OID}" ] && [ "${PARSED_ROLLBACK_DB_OID}" != "NONE" ]; then
    if [[ ! "${PARSED_ROLLBACK_DB_OID}" =~ ^[0-9]+$ ]]; then
      echo "❌ ERROR: Invalid ROLLBACK_DB_OID in state file: '${PARSED_ROLLBACK_DB_OID}'" >&2
      return 1
    fi
  fi

  # In VERSION 1.1, validate that OIDs are recorded when past initial staging
  if [ "${PARSED_VERSION}" = "1.1" ]; then
    case "${PARSED_STATE}" in
      STAGED_VALIDATED|QUARANTINING_DB|QUARANTINING_STORAGE|QUARANTINED|PROMOTING_DB|DB_PROMOTED|PROMOTING_STORAGE|STORAGE_PROMOTED|CUTOVER_COMMITTED|PURGING_ROLLBACK)
        if [[ ! "${PARSED_STAGING_DB_OID}" =~ ^[0-9]+$ ]]; then
          echo "❌ ERROR: VERSION 1.1 state file missing numeric STAGING_DB_OID in state '${PARSED_STATE}' in: ${sf}" >&2
          return 1
        fi
        if [ "${PARSED_TARGET_DB_EXISTS}" = "1" ] && [[ ! "${PARSED_ROLLBACK_DB_OID}" =~ ^[0-9]+$ ]]; then
          echo "❌ ERROR: VERSION 1.1 state file missing numeric ROLLBACK_DB_OID when TARGET_DB_EXISTS=1 in: ${sf}" >&2
          return 1
        fi
        ;;
    esac
  fi

  # If target storage was tracked, TARGET_STORAGE must be present
  if [ "${PARSED_TARGET_STORAGE_EXISTS}" = "1" ] && { [ -z "${PARSED_TARGET_STORAGE}" ] || [ "${PARSED_TARGET_STORAGE}" = "NONE" ]; }; then
    echo "❌ ERROR: State file missing mandatory TARGET_STORAGE when TARGET_STORAGE_EXISTS=1 in: ${sf}" >&2
    return 1
  fi

  # Validate state enum
  case "${PARSED_STATE}" in
    STAGING|STAGED_VALIDATED|QUARANTINING_DB|QUARANTINING_STORAGE|QUARANTINED|PROMOTING_DB|DB_PROMOTED|PROMOTING_STORAGE|STORAGE_PROMOTED|CUTOVER_COMMITTED|PURGING_ROLLBACK)
      ;;
    *)
      echo "❌ ERROR: Invalid or unsupported STATE '${PARSED_STATE}' in state file: ${sf}" >&2
      return 1
      ;;
  esac

  # Validate database identifiers strictly
  if ! validate_db_name "${PARSED_TARGET_DB}"; then
    echo "❌ ERROR: Invalid TARGET_DB name in state file: '${PARSED_TARGET_DB}'" >&2
    return 1
  fi
  if ! validate_db_name "${PARSED_STAGING_DB}"; then
    echo "❌ ERROR: Invalid STAGING_DB name in state file: '${PARSED_STAGING_DB}'" >&2
    return 1
  fi
  if ! validate_db_name "${PARSED_ROLLBACK_DB}"; then
    echo "❌ ERROR: Invalid ROLLBACK_DB name in state file: '${PARSED_ROLLBACK_DB}'" >&2
    return 1
  fi

  # Reject system databases
  if [[ "${PARSED_TARGET_DB}" =~ ^(postgres|template0|template1)$ ]] || \
     [[ "${PARSED_STAGING_DB}" =~ ^(postgres|template0|template1)$ ]] || \
     [[ "${PARSED_ROLLBACK_DB}" =~ ^(postgres|template0|template1)$ ]]; then
    echo "❌ ERROR: State file contains prohibited system database identifier." >&2
    return 1
  fi

  # Verify naming relationships (prevent arbitrary DB renaming attacks)
  if [[ ! "${PARSED_STAGING_DB}" =~ ^${PARSED_TARGET_DB}_staging_ ]]; then
    echo "❌ ERROR: STAGING_DB '${PARSED_STAGING_DB}' does not match prefix '${PARSED_TARGET_DB}_staging_'" >&2
    return 1
  fi
  if [[ ! "${PARSED_ROLLBACK_DB}" =~ ^${PARSED_TARGET_DB}_prerestore_ ]]; then
    echo "❌ ERROR: ROLLBACK_DB '${PARSED_ROLLBACK_DB}' does not match prefix '${PARSED_TARGET_DB}_prerestore_'" >&2
    return 1
  fi

  # Validate storage paths (only if storage was part of this cutover)
  if [ -n "${PARSED_TARGET_STORAGE}" ] && [ "${PARSED_TARGET_STORAGE}" != "NONE" ]; then
    if [[ ! "${PARSED_TARGET_STORAGE}" =~ ^/ ]] || [[ "${PARSED_TARGET_STORAGE}" =~ \.\. ]]; then
      echo "❌ ERROR: Invalid TARGET_STORAGE path in state file: '${PARSED_TARGET_STORAGE}'" >&2
      return 1
    fi

    local tgt_root
    tgt_root="$(dirname "${PARSED_TARGET_STORAGE}")"
    if [[ "${PARSED_TARGET_STORAGE}" =~ ^/(bin|sbin|usr|etc|var|root|tmp|proc|sys|dev)/?$ ]] || [ "${PARSED_TARGET_STORAGE}" = "/" ]; then
      echo "❌ ERROR: TARGET_STORAGE resolves to prohibited system directory: '${PARSED_TARGET_STORAGE}'" >&2
      return 1
    fi

    if [ -n "${PARSED_STAGING_STORAGE}" ] && [ "${PARSED_STAGING_STORAGE}" != "NONE" ]; then
      local staging_parent
      staging_parent="$(dirname "${PARSED_STAGING_STORAGE}")"
      if [[ ! "${PARSED_STAGING_STORAGE}" =~ ^/ ]] || [[ "${PARSED_STAGING_STORAGE}" =~ \.\. ]] || \
         { [ "${staging_parent}" != "${tgt_root}" ] && [ "${staging_parent}" != "${PARSED_TARGET_STORAGE}" ]; }; then
        echo "❌ ERROR: STAGING_STORAGE does not share expected parent root '${tgt_root}' or '${PARSED_TARGET_STORAGE}': '${PARSED_STAGING_STORAGE}'" >&2
        return 1
      fi
    fi

    if [ -n "${PARSED_ROLLBACK_STORAGE}" ] && [ "${PARSED_ROLLBACK_STORAGE}" != "NONE" ]; then
      local rollback_parent
      rollback_parent="$(dirname "${PARSED_ROLLBACK_STORAGE}")"
      if [[ ! "${PARSED_ROLLBACK_STORAGE}" =~ ^/ ]] || [[ "${PARSED_ROLLBACK_STORAGE}" =~ \.\. ]] || \
         { [ "${rollback_parent}" != "${tgt_root}" ] && [ "${rollback_parent}" != "${PARSED_TARGET_STORAGE}" ]; }; then
        echo "❌ ERROR: ROLLBACK_STORAGE does not share expected parent root '${tgt_root}' or '${PARSED_TARGET_STORAGE}': '${PARSED_ROLLBACK_STORAGE}'" >&2
        return 1
      fi
    fi
  fi

  return 0
}

# ------------------------------------------------------------------------------
# Helper: Mountpoint Detection & Storage Cutover Isolation
# ------------------------------------------------------------------------------
is_mountpoint() {
  local target_path="$1"
  [ -z "${target_path}" ] && return 1
  [ ! -d "${target_path}" ] && return 1

  if [ "${TEST_FORCE_TARGET_STORAGE_IS_MOUNTPOINT:-}" = "1" ] || [ "${TEST_FORCE_TARGET_STORAGE_IS_MOUNTPOINT:-}" = "yes" ]; then
    return 0
  fi

  if command -v mountpoint >/dev/null 2>&1; then
    mountpoint -q "${target_path}" && return 0
  fi

  ruby -e '
    p = ARGV[0]
    exit(1) unless File.directory?(p)
    real = File.realpath(p)
    parent = File.realpath(File.join(p, ".."))
    exit(0) if real == "/"
    s1 = File.stat(real)
    s2 = File.stat(parent)
    exit(s1.dev != s2.dev || (s1.ino == s2.ino && s1.dev == s2.dev) ? 0 : 1)
  ' "${target_path}" 2>/dev/null && return 0

  return 1
}

safe_move_storage_item() {
  local src="$1"
  local dest_dir="$2"
  local op_context="${3:-move}"
  local base
  base="$(basename "${src}")"

  # Test-only failure injection: allow tests to specify which item name or operation should fail
  # Strictly inert in production (RAILS_ENV=production)
  if [ "${RAILS_ENV:-development}" != "production" ]; then
    if [ -n "${TEST_INJECT_STORAGE_MOVE_FAIL_ITEM:-}" ] && [ "${base}" = "${TEST_INJECT_STORAGE_MOVE_FAIL_ITEM}" ]; then
      if [ -z "${TEST_INJECT_STORAGE_MOVE_FAIL_OP:-}" ] || [ "${op_context}" = "${TEST_INJECT_STORAGE_MOVE_FAIL_OP}" ]; then
        echo "⚠️ [TEST INJECTION] Simulating move failure for item '${base}' in operation '${op_context}'" >&2
        return 1
      fi
    fi
  fi

  if ! mv "${src}" "${dest_dir}/"; then
    echo "❌ ERROR: Failed to move storage item '${base}' to '${dest_dir}' (operation: ${op_context})" >&2
    return 1
  fi
  return 0
}

quarantine_storage_dir() {
  local target_dir="$1"
  local quarantine_dir="$2"
  local is_mount="${3:-0}"

  if [ "${is_mount}" -eq 1 ]; then
    if ! mkdir -p "${quarantine_dir}"; then
      echo "❌ ERROR: Failed to create quarantine directory '${quarantine_dir}'" >&2
      return 1
    fi

    local move_failed=0
    local failed_item=""
    local moved_items=()

    for item in "${target_dir}"/* "${target_dir}"/.*; do
      [ ! -e "${item}" ] && continue
      local base
      base="$(basename "${item}")"
      [ "${base}" = "." ] || [ "${base}" = ".." ] && continue
      case "${base}" in
        .staging_*|.prerestore_*|.rollback_*|backups)
          continue
          ;;
        *)
          if ! safe_move_storage_item "${item}" "${quarantine_dir}" "quarantine"; then
            move_failed=1
            failed_item="${base}"
            break
          fi
          moved_items+=("${base}")
          ;;
      esac
    done

    if [ "${move_failed}" -ne 0 ]; then
      echo "❌ ERROR: Quarantine aborted due to failure moving item '${failed_item}'. Compensating by restoring moved items..." >&2
      local comp_failed=0
      if [ "${#moved_items[@]}" -gt 0 ]; then
        for q_base in "${moved_items[@]}"; do
          local q_item="${quarantine_dir}/${q_base}"
          if [ -e "${q_item}" ]; then
            if ! mv "${q_item}" "${target_dir}/"; then
              echo "❌ CRITICAL COMPENSATION ERROR: Failed to restore item '${q_base}' to '${target_dir}' from '${quarantine_dir}'!" >&2
              comp_failed=1
            fi
          fi
        done
      fi

      # Only remove quarantine_dir if all items were successfully restored back
      if [ "${comp_failed}" -eq 0 ]; then
        rm -rf "${quarantine_dir}" 2>/dev/null || true
      else
        echo "⚠️ WARNING: Quarantine directory '${quarantine_dir}' preserved because compensation could not restore all items." >&2
      fi
      return 1
    fi
  else
    if ! mv "${target_dir}" "${quarantine_dir}"; then
      echo "❌ ERROR: Failed to move target storage directory '${target_dir}' to '${quarantine_dir}'" >&2
      return 1
    fi
  fi
  return 0
}

promote_storage_dir() {
  local staging_dir="$1"
  local target_dir="$2"
  local is_mount="${3:-0}"

  if [ "${is_mount}" -eq 1 ]; then
    local move_failed=0
    local failed_item=""
    local moved_items=()

    for item in "${staging_dir}"/* "${staging_dir}"/.*; do
      [ ! -e "${item}" ] && continue
      local base
      base="$(basename "${item}")"
      [ "${base}" = "." ] || [ "${base}" = ".." ] && continue
      if ! safe_move_storage_item "${item}" "${target_dir}" "promote"; then
        move_failed=1
        failed_item="${base}"
        break
      fi
      moved_items+=("${base}")
    done

    if [ "${move_failed}" -ne 0 ]; then
      echo "❌ ERROR: Promotion aborted due to failure moving item '${failed_item}'. Compensating by restoring moved items to staging..." >&2
      local comp_failed=0
      if [ "${#moved_items[@]}" -gt 0 ]; then
        for p_base in "${moved_items[@]}"; do
          local p_item="${target_dir}/${p_base}"
          if [ -e "${p_item}" ]; then
            if ! mv "${p_item}" "${staging_dir}/"; then
              echo "❌ CRITICAL COMPENSATION ERROR: Failed to move promoted item '${p_base}' back to '${staging_dir}'!" >&2
              comp_failed=1
            fi
          fi
        done
      fi

      # Under NO circumstances delete staging_dir after a promotion failure
      echo "⚠️ Staging directory '${staging_dir}' preserved with all staged assets." >&2
      return 1
    fi

    # Verification before cleanup: ensure staging_dir has NO remaining payload items before rm -rf
    local remaining=""
    for rem in "${staging_dir}"/* "${staging_dir}"/.*; do
      [ ! -e "${rem}" ] && continue
      local r_base
      r_base="$(basename "${rem}")"
      [ "${r_base}" = "." ] || [ "${r_base}" = ".." ] && continue
      remaining="${remaining} ${r_base}"
    done

    if [ -n "${remaining}" ]; then
      echo "❌ CRITICAL SAFETY ERROR: Staging directory '${staging_dir}' still contains unmoved items:${remaining}!" >&2
      echo "       Refusing to delete staging directory. Promotion marked as failed." >&2
      return 1
    fi

    rm -rf "${staging_dir}"
  else
    mkdir -p "$(dirname "${target_dir}")"
    if ! mv "${staging_dir}" "${target_dir}"; then
      echo "❌ ERROR: Failed to move staging storage directory '${staging_dir}' to '${target_dir}'" >&2
      return 1
    fi
  fi
  return 0
}

reinstate_quarantined_storage() {
  local target_dir="$1"
  local quarantine_dir="$2"
  local is_mount="${3:-0}"
  local clean_target_first="${4:-0}"

  [ -z "${quarantine_dir}" ] || [ ! -d "${quarantine_dir}" ] && return 0

  if [ "${is_mount}" -eq 1 ]; then
    if [ "${clean_target_first}" -eq 1 ] && [ -d "${target_dir}" ]; then
      for item in "${target_dir}"/* "${target_dir}"/.*; do
        [ ! -e "${item}" ] && continue
        local base
        base="$(basename "${item}")"
        [ "${base}" = "." ] || [ "${base}" = ".." ] && continue
        case "${base}" in
          .staging_*|.prerestore_*|.rollback_*|backups)
            continue
            ;;
          *)
            rm -rf "${item}"
            if [ -e "${item}" ]; then
              echo "❌ ERROR: Failed to clean pre-existing target item '${item}' before reinstatement" >&2
              return 1
            fi
            ;;
        esac
      done
    fi

    local move_failed=0
    local failed_item=""

    for item in "${quarantine_dir}"/* "${quarantine_dir}"/.*; do
      [ ! -e "${item}" ] && continue
      local base
      base="$(basename "${item}")"
      [ "${base}" = "." ] || [ "${base}" = ".." ] && continue
      if ! safe_move_storage_item "${item}" "${target_dir}" "reinstate"; then
        move_failed=1
        failed_item="${base}"
        break
      fi
    done

    if [ "${move_failed}" -ne 0 ]; then
      echo "❌ CRITICAL REINSTATEMENT ERROR: Failed to reinstate quarantined item '${failed_item}' into '${target_dir}'!" >&2
      echo "       Quarantine directory '${quarantine_dir}' is PRESERVED with all remaining original files." >&2
      return 1
    fi

    # Verification before cleanup: ensure quarantine_dir has NO remaining payload items before rm -rf
    local remaining=""
    for rem in "${quarantine_dir}"/* "${quarantine_dir}"/.*; do
      [ ! -e "${rem}" ] && continue
      local r_base
      r_base="$(basename "${rem}")"
      [ "${r_base}" = "." ] || [ "${r_base}" = ".." ] && continue
      remaining="${remaining} ${r_base}"
    done

    if [ -n "${remaining}" ]; then
      echo "❌ CRITICAL SAFETY ERROR: Quarantine directory '${quarantine_dir}' still contains unmoved original files:${remaining}!" >&2
      echo "       Refusing to delete quarantine directory. Reinstatement marked as incomplete." >&2
      return 1
    fi

    rm -rf "${quarantine_dir}"
  else
    if [ "${clean_target_first}" -eq 1 ]; then
      rm -rf "${target_dir}"
      if [ -d "${target_dir}" ]; then
        echo "❌ ERROR: Failed to remove target directory '${target_dir}' before reinstatement" >&2
        return 1
      fi
    fi
    if [ ! -d "${target_dir}" ]; then
      if ! mv "${quarantine_dir}" "${target_dir}"; then
        echo "❌ ERROR: Failed to rename quarantine storage '${quarantine_dir}' to '${target_dir}'" >&2
        return 1
      fi
    elif [ -d "${quarantine_dir}" ]; then
      echo "❌ ERROR: Target directory '${target_dir}' exists; cannot rename quarantine directory '${quarantine_dir}'" >&2
      return 1
    fi
  fi
  return 0
}

purge_quarantined_storage() {
  local quarantine_dir="$1"
  local target_dir="$2"
  local is_mount="${3:-0}"

  [ -z "${quarantine_dir}" ] || [ ! -d "${quarantine_dir}" ] && return 0

  local base
  base="$(basename "${quarantine_dir}")"
  if [[ ! "${base}" =~ ^\.?prerestore_ ]] && [[ ! "${base}" =~ _prerestore_ ]]; then
    echo "❌ SAFETY GUARD: Refusing to purge unverified quarantine path '${quarantine_dir}'" >&2
    return 1
  fi

  if [ "${is_mount}" -eq 1 ]; then
    if [ "$(dirname "${quarantine_dir}")" != "${target_dir}" ]; then
      echo "❌ SAFETY GUARD: Mountpoint quarantine '${quarantine_dir}' is not directly inside '${target_dir}'" >&2
      return 1
    fi
  fi

  rm -rf "${quarantine_dir}"
}

# ------------------------------------------------------------------------------
# Helper: Deterministic Database Catalog & Cutover State Reconciliation
# ------------------------------------------------------------------------------
reconcile_and_rollback_database() {
  local tgt_db="$1"
  local stg_db="$2"
  local rb_db="$3"
  local tgt_exists="$4"             # 0 or 1
  local expected_stg_oid="${5:-NONE}"
  local expected_rb_oid="${6:-NONE}"

  echo "--> Reconciling database catalog state with cutover state..."

  # Terminate active connections to relevant databases
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
    "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('${tgt_db}', '${stg_db}', '${rb_db}') AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true

  # Query live catalog OIDs
  local cur_tgt_oid cur_stg_oid cur_rb_oid
  cur_tgt_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT oid FROM pg_database WHERE datname='${tgt_db}';" 2>/dev/null || echo "QUERY_FAILED")"
  cur_stg_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT oid FROM pg_database WHERE datname='${stg_db}';" 2>/dev/null || echo "QUERY_FAILED")"
  cur_rb_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT oid FROM pg_database WHERE datname='${rb_db}';" 2>/dev/null || echo "QUERY_FAILED")"

  if [ "${cur_tgt_oid}" = "QUERY_FAILED" ] || [ "${cur_stg_oid}" = "QUERY_FAILED" ] || [ "${cur_rb_oid}" = "QUERY_FAILED" ]; then
    echo "❌ CRITICAL SAFETY ERROR: Failed to query PostgreSQL catalog for database OIDs." >&2
    return 1
  fi

  local has_tgt=0 has_stg=0 has_rb=0
  [ -n "${cur_tgt_oid}" ] && has_tgt=1
  [ -n "${cur_stg_oid}" ] && has_stg=1
  [ -n "${cur_rb_oid}" ] && has_rb=1

  local oids_present=0
  if [ -n "${expected_stg_oid}" ] && [ "${expected_stg_oid}" != "NONE" ]; then
    oids_present=1
  fi

  if [ "${oids_present}" -eq 1 ]; then
    # ------------------------------------------------------------------------
    # OID-based Reconciliation (VERSION >= 1.1)
    # ------------------------------------------------------------------------
    echo "    Catalog OIDs: target='${cur_tgt_oid:-ABSENT}', staging='${cur_stg_oid:-ABSENT}', rollback='${cur_rb_oid:-ABSENT}'"
    echo "    Expected OIDs: staging='${expected_stg_oid}', rollback='${expected_rb_oid}'"

    # Pre-flight consistency check: if pre-restore target existed, rollback DB must exist unless target already has rollback OID
    if [ "${tgt_exists}" -eq 1 ]; then
      if [ "${has_tgt}" -eq 1 ] && [ "${expected_rb_oid}" != "NONE" ] && [ "${cur_tgt_oid}" = "${expected_rb_oid}" ]; then
        : # Already recovered or never renamed
      else
        if [ "${has_rb}" -eq 0 ]; then
          echo "❌ CRITICAL SAFETY ERROR: Pre-restore target database existed, but rollback database '${rb_db}' is missing from catalog!" >&2
          echo "       Refusing to mutate databases. Manual operator intervention required." >&2
          return 1
        fi
        if [ "${expected_rb_oid}" != "NONE" ] && [ "${cur_rb_oid}" != "${expected_rb_oid}" ]; then
          echo "❌ CRITICAL SAFETY ERROR: Rollback database '${rb_db}' exists with unexpected OID (${cur_rb_oid}, expected ${expected_rb_oid})!" >&2
          echo "       Refusing to mutate databases. Manual operator intervention required." >&2
          return 1
        fi
      fi
    fi

    # Step 1: Handle current target database
    if [ "${has_tgt}" -eq 1 ]; then
      if [ "${cur_tgt_oid}" = "${expected_stg_oid}" ]; then
        echo "    Detected: Target database '${tgt_db}' has OID ${cur_tgt_oid} matching restored staging database."
        echo "    Reversing database promotion: renaming '${tgt_db}' back to '${stg_db}'..."

        if [ "${has_stg}" -eq 1 ]; then
          echo "    Dropping stale staging database '${stg_db}' (OID ${cur_stg_oid}) before rename..."
          psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
            "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true
        fi

        if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "ALTER DATABASE \"${tgt_db}\" RENAME TO \"${stg_db}\";"; then
          echo "❌ CRITICAL ERROR: Failed to rename promoted database '${tgt_db}' back to '${stg_db}'!" >&2
          return 1
        fi
        has_tgt=0
        cur_tgt_oid=""
        has_stg=1
        cur_stg_oid="${expected_stg_oid}"

      elif [ "${expected_rb_oid}" != "NONE" ] && [ "${cur_tgt_oid}" = "${expected_rb_oid}" ]; then
        echo "    Detected: Target database '${tgt_db}' has OID ${cur_tgt_oid} matching original pre-restore database."
        echo "    Target database is already in the original pre-restore generation."

      else
        echo "❌ CRITICAL SAFETY ERROR: Target database '${tgt_db}' exists with unexpected OID (${cur_tgt_oid})!" >&2
        echo "       Expected staging OID: ${expected_stg_oid}" >&2
        echo "       Expected rollback OID: ${expected_rb_oid}" >&2
        echo "       Refusing to drop or overwrite unknown database '${tgt_db}'. Manual operator review required." >&2
        return 1
      fi
    fi

    # Step 2: Restore rollback database to target database (if pre-restore target existed)
    if [ "${has_tgt}" -eq 0 ]; then
      if [ "${tgt_exists}" -eq 1 ]; then
        if [ "${has_rb}" -eq 1 ]; then
          echo "    Restoring original target database from rollback quarantine '${rb_db}'..."
          if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
            "ALTER DATABASE \"${rb_db}\" RENAME TO \"${tgt_db}\";"; then
            echo "❌ CRITICAL ERROR: Failed to rename rollback database '${rb_db}' to '${tgt_db}'!" >&2
            return 1
          fi
          has_tgt=1
          cur_tgt_oid="${cur_rb_oid}"
          has_rb=0
          cur_rb_oid=""
        else
          echo "❌ CRITICAL SAFETY ERROR: Pre-restore target database missing and rollback database absent!" >&2
          return 1
        fi
      else
        echo "    Pre-restore target database did not exist; leaving target database absent."
      fi
    fi

    # Step 3: Staging database cleanup
    if [ "${has_stg}" -eq 1 ]; then
      if [ "${cur_stg_oid}" = "${expected_stg_oid}" ]; then
        echo "    Dropping verified staging database '${stg_db}'..."
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true
      else
        echo "⚠️ WARNING: Staging database '${stg_db}' has OID ${cur_stg_oid} (expected ${expected_stg_oid}); preserving for safety." >&2
      fi
    fi

    # Step 4: Final verification of target database identity
    if [ "${tgt_exists}" -eq 1 ]; then
      local verify_tgt_oid
      verify_tgt_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
        "SELECT oid FROM pg_database WHERE datname='${tgt_db}';" 2>/dev/null || echo "")"
      if [ -z "${verify_tgt_oid}" ]; then
        echo "❌ CRITICAL SAFETY ERROR: Target database '${tgt_db}' missing after reconciliation!" >&2
        return 1
      fi
      if [ "${expected_rb_oid}" != "NONE" ] && [ "${verify_tgt_oid}" != "${expected_rb_oid}" ]; then
        echo "❌ CRITICAL SAFETY ERROR: Final target database '${tgt_db}' has OID ${verify_tgt_oid}, expected original ${expected_rb_oid}!" >&2
        return 1
      fi
      echo "    ✅ Verified target database '${tgt_db}' contains original generation (OID ${verify_tgt_oid})."
    fi

    return 0

  else
    # ------------------------------------------------------------------------
    # Legacy State Reconciliation (VERSION 1.0, No OIDs recorded)
    # ------------------------------------------------------------------------
    echo "    Reconciling legacy state (no OIDs recorded in state file)..."
    echo "    Catalog presence: target=${has_tgt}, staging=${has_stg}, rollback=${has_rb}"

    if [ "${tgt_exists}" -eq 1 ]; then
      if [ "${has_tgt}" -eq 1 ] && [ "${has_rb}" -eq 1 ] && [ "${has_stg}" -eq 0 ]; then
        echo "    Detected legacy promotion: target exists, rollback exists, staging absent."
        echo "    Reversing promotion: renaming '${tgt_db}' to '${stg_db}'..."
        if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "ALTER DATABASE \"${tgt_db}\" RENAME TO \"${stg_db}\";"; then
          echo "❌ CRITICAL ERROR: Failed to rename promoted database '${tgt_db}' to '${stg_db}'!" >&2
          return 1
        fi
        echo "    Restoring rollback database '${rb_db}' to '${tgt_db}'..."
        if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "ALTER DATABASE \"${rb_db}\" RENAME TO \"${tgt_db}\";"; then
          echo "❌ CRITICAL ERROR: Failed to restore rollback database '${rb_db}' to '${tgt_db}'!" >&2
          return 1
        fi
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true

      elif [ "${has_tgt}" -eq 0 ] && [ "${has_rb}" -eq 1 ]; then
        echo "    Detected unpromoted state: restoring rollback database '${rb_db}' to '${tgt_db}'..."
        if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "ALTER DATABASE \"${rb_db}\" RENAME TO \"${tgt_db}\";"; then
          echo "❌ CRITICAL ERROR: Failed to restore rollback database '${rb_db}' to '${tgt_db}'!" >&2
          return 1
        fi
        if [ "${has_stg}" -eq 1 ]; then
          psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
            "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true
        fi

      elif [ "${has_tgt}" -eq 1 ] && [ "${has_rb}" -eq 0 ] && [ "${has_stg}" -eq 1 ]; then
        echo "    Target was untouched prior to failure. Dropping staging database '${stg_db}'..."
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true

      elif [ "${has_tgt}" -eq 1 ] && [ "${has_rb}" -eq 0 ] && [ "${has_stg}" -eq 0 ]; then
        echo "    Target database present, rollback and staging absent. Assuming already restored."

      else
        echo "❌ CRITICAL SAFETY ERROR: Ambiguous or contradictory legacy catalog state!" >&2
        echo "       target=${has_tgt}, staging=${has_stg}, rollback=${has_rb}" >&2
        echo "       Cannot determine database generations safely without OIDs. Refusing to guess." >&2
        return 1
      fi
    else
      if [ "${has_tgt}" -eq 1 ] && [ "${has_stg}" -eq 0 ]; then
        echo "    Dropping promoted staging database '${tgt_db}'..."
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${tgt_db}\";" >/dev/null 2>&1 || true
      elif [ "${has_stg}" -eq 1 ]; then
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${stg_db}\";" >/dev/null 2>&1 || true
      fi
    fi

    return 0
  fi
}

# ------------------------------------------------------------------------------
# 4. Action: Restore Database & Active Storage from Encrypted Archives (Safe by Default)
# ------------------------------------------------------------------------------
run_restore() {
  local db_enc_file="$1"
  local storage_enc_file="${2:-}"
  local manifest_enc_file="${3:-}"

  # --- SAFEGUARD: Validate User-Supplied Archive Paths (FIND-ADV-03) ---
  validate_archive_input "${db_enc_file}" "Database encrypted archive" "mandatory" || return 1
  if [ -n "${storage_enc_file}" ]; then
    validate_archive_input "${storage_enc_file}" "Storage encrypted archive" "mandatory" || return 1
  fi
  if [ -n "${manifest_enc_file}" ]; then
    validate_archive_input "${manifest_enc_file}" "Manifest encrypted archive" "mandatory" || return 1
  fi

  # --- SAFEGUARD: Storage directory safety checks & resolution ---
  local target_storage=""
  if [ -n "${storage_enc_file}" ]; then
    if [ -z "${TARGET_STORAGE_DIR:-}" ]; then
      echo "❌ REFUSING RESTORE: TARGET_STORAGE_DIR must be explicitly specified when restoring storage (e.g. TARGET_STORAGE_DIR=/var/restore_storage)." >&2
      echo "       The restore command will never default to live storage without explicit specification." >&2
      return 1
    fi
    target_storage="${TARGET_STORAGE_DIR}"
  elif [ -n "${TARGET_STORAGE_DIR:-}" ]; then
    target_storage="${TARGET_STORAGE_DIR}"
  fi

  if [ -n "${target_storage}" ]; then
    if [[ "${target_storage}" =~ ^(/|/etc|/usr|/bin|/var|/home|/rails)$ ]]; then
      echo "❌ ERROR: TARGET_STORAGE_DIR cannot be a system root directory: '${target_storage}'." >&2
      return 1
    fi

    # Safety check: target storage must not overlap with backup directory
    if paths_overlap "${target_storage}" "${BACKUP_DIR}"; then
      echo "❌ CRITICAL SAFETY GUARD: TARGET_STORAGE_DIR '${target_storage}' and BACKUP_DIR '${BACKUP_DIR}' overlap!" >&2
      echo "       Refusing to restore storage when backup archives are inside the target storage directory." >&2
      return 1
    fi

    # Check target storage overlap with archives
    validate_archive_input "${db_enc_file}" "Database encrypted archive" "mandatory" "${target_storage}" || return 1
    if [ -n "${storage_enc_file}" ]; then
      validate_archive_input "${storage_enc_file}" "Storage encrypted archive" "mandatory" "${target_storage}" || return 1
    fi
  fi

  # Discover manifest file if not explicitly passed
  local discovered_manifest=""
  if [ -z "${manifest_enc_file}" ] && [ -n "${db_enc_file}" ]; then
    local archive_dir
    archive_dir="$(dirname "${db_enc_file}")"
    local db_basename
    db_basename="$(basename "${db_enc_file}")"
    if [[ "${db_basename}" =~ carty_backup_([0-9]{8}_[0-9]{6}) ]]; then
      local ts="${BASH_REMATCH[1]}"
      if [ -f "${archive_dir}/carty_manifest_${ts}.json.enc" ]; then
        discovered_manifest="${archive_dir}/carty_manifest_${ts}.json.enc"
      fi
    fi
  fi

  if [ -n "${manifest_enc_file}" ]; then
    validate_archive_input "${manifest_enc_file}" "Manifest encrypted archive" "mandatory" "${target_storage}" || return 1
  elif [ -n "${discovered_manifest}" ]; then
    validate_archive_input "${discovered_manifest}" "Discovered manifest encrypted archive" "optional" "${target_storage}" || return 1
    manifest_enc_file="${discovered_manifest}"
  fi

  # --- SAFEGUARD 1: TARGET_DB must be explicitly specified ---
  if [ -z "${TARGET_DB:-}" ]; then
    echo "❌ REFUSING RESTORE: TARGET_DB must be explicitly specified (e.g. TARGET_DB=ecommerce_restore_test)." >&2
    echo "       The restore command will never guess or default to the live database '${DB_NAME}'." >&2
    return 1
  fi
  local target_db="${TARGET_DB}"

  # --- SAFEGUARD 2: Target database name format and system catalogs ---
  if ! validate_db_name "${target_db}"; then
    if [[ "${target_db}" =~ ^(postgres|template0|template1)$ ]]; then
      echo "❌ ERROR: Refusing to restore into PostgreSQL system database '${target_db}'." >&2
    else
      echo "❌ ERROR: Invalid target database name '${target_db}'. Only alphanumeric characters and underscores are allowed." >&2
    fi
    return 1
  fi

  # Acquire mutual exclusion concurrency lock before inspecting state or touching resources
  acquire_cutover_lock "${target_db}" || return 1

  # --- SAFEGUARD 3: Target connection verification & identity check ---
  echo "--> Validating connection to PostgreSQL server at ${DB_HOST}:${DB_PORT}..."
  local conn_info
  conn_info="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT current_user || '|' || coalesce(inet_server_addr()::text, 'local') || '|' || inet_server_port() || '|' || current_database();" 2>&1)" || {
    echo "❌ ERROR: Failed to authenticate to PostgreSQL server at ${DB_HOST}:${DB_PORT} as user '${DB_USER}'." >&2
    echo "       Connection error: ${conn_info}" >&2
    release_cutover_lock "${target_db}"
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
      release_cutover_lock "${target_db}"
      return 1
    fi
    if [ "${CONFIRM_DESTRUCTIVE_RESTORE:-}" != "yes" ]; then
      echo "❌ SAFETY GUARD: TARGET_DB '${target_db}' matches live database. You must also specify CONFIRM_DESTRUCTIVE_RESTORE=yes." >&2
      release_cutover_lock "${target_db}"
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
      release_cutover_lock "${target_db}"
      return 1
    fi
  fi

  # --- SAFEGUARD 6: Storage destructive overwrite opt-in ---
  if [ -n "${target_storage}" ] && [ -d "${target_storage}" ]; then
    local existing_files
    existing_files="$(find "${target_storage}" -mindepth 1 -maxdepth 1 ! -name "backups" ! -name ".*" 2>/dev/null | head -n 1 || true)"
    if [ -n "${existing_files}" ] && [ "${CONFIRM_DESTRUCTIVE_RESTORE:-}" != "yes" ]; then
      echo "❌ SAFETY GUARD: Target storage directory '${target_storage}' already contains files." >&2
      echo "       To overwrite existing storage files, you must explicitly set CONFIRM_DESTRUCTIVE_RESTORE=yes." >&2
      release_cutover_lock "${target_db}"
      return 1
    fi
  fi

  local target_storage_is_mountpoint=0
  if [ -n "${target_storage}" ] && is_mountpoint "${target_storage}"; then
    target_storage_is_mountpoint=1
  fi

  # Temporary staging files for decryption and staging targets
  local tmp_decrypted_manifest=""
  local tmp_decrypted_db="${BACKUP_DIR}/tmp_restore_db_$$.sql.gz"
  local tmp_decrypted_storage="${BACKUP_DIR}/tmp_restore_storage_$$.tar.gz"
  local staging_db="${target_db}_staging_$$"
  local staging_storage=""
  if [ -n "${target_storage}" ]; then
    if [ "${target_storage_is_mountpoint}" -eq 1 ]; then
      staging_storage="${target_storage}/.staging_$$"
    else
      staging_storage="${target_storage}_staging_$$"
    fi
  fi

  # Cutover state machine tracking variables
  local cutover_phase="STAGING"
  local rollback_db=""
  local rollback_storage=""
  local target_db_exists=0
  local target_storage_exists=0
  local staging_db_oid="NONE"
  local rollback_db_oid="NONE"
  local state_file="${BACKUP_DIR}/.restore_cutover_${target_db}.state"

  if [ "${db_exists}" = "1" ]; then
    target_db_exists=1
    rollback_db_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
      "SELECT oid FROM pg_database WHERE datname='${target_db}';" 2>/dev/null || echo "")"
    if [ -z "${rollback_db_oid}" ]; then
      echo "❌ ERROR: Failed to query OID for existing target database '${target_db}'." >&2
      release_cutover_lock "${target_db}"
      return 1
    fi
  fi
  if [ -n "${target_storage}" ] && [ -d "${target_storage}" ]; then
    target_storage_exists=1
  fi

  # Crash safety guard: Ensure no previous incomplete restore left a state file
  if [ -f "${state_file}" ]; then
    echo "❌ CRITICAL SAFETY GUARD: Prior cutover state file detected at '${state_file}'!" >&2
    echo "       A previous restore operation may have been interrupted during promotion." >&2
    echo "--- [Cutover State File Contents] ---" >&2
    cat "${state_file}" >&2
    echo "-------------------------------------" >&2
    echo "       To inspect or rollback the previous state, run:" >&2
    echo "         ${SCRIPT_NAME} rollback-cutover \"${target_db}\"" >&2
    echo "       Refusing to proceed until previous state is resolved." >&2
    release_cutover_lock "${target_db}"
    return 1
  fi

  record_cutover_state() {
    cutover_phase="$1"
    if [ "${TEST_INJECT_STATE_WRITE_FAIL_PHASE:-}" = "${cutover_phase}" ]; then
      echo "--> [TEST SIMULATION] Injected state write failure during phase: ${cutover_phase}" >&2
      return 1
    fi
    local tmp_state="${state_file}.tmp.$$.${RANDOM}"
    cat <<EOF > "${tmp_state}"
VERSION=1.1
STATE=${cutover_phase}
TARGET_DB=${target_db}
TARGET_STORAGE=${target_storage:-NONE}
STAGING_DB=${staging_db}
STAGING_DB_OID=${staging_db_oid:-NONE}
STAGING_STORAGE=${staging_storage:-NONE}
ROLLBACK_DB=${rollback_db}
ROLLBACK_DB_OID=${rollback_db_oid:-NONE}
ROLLBACK_STORAGE=${rollback_storage:-NONE}
TARGET_DB_EXISTS=${target_db_exists}
TARGET_STORAGE_EXISTS=${target_storage_exists}
TARGET_STORAGE_IS_MOUNTPOINT=${target_storage_is_mountpoint}
TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
PID=$$
EOF
    chmod 0600 "${tmp_state}" 2>/dev/null || true
    sync -d "${tmp_state}" 2>/dev/null || sync "${tmp_state}" 2>/dev/null || true
    mv -f "${tmp_state}" "${state_file}"
    sync "$(dirname "${state_file}")" 2>/dev/null || true
  }

  cleanup_restore_tmp() {
    local cur_phase="${cutover_phase:-}"
    # If cutover completed successfully, skip rollback
    if [ "${cur_phase}" = "COMPLETED" ]; then
      release_cutover_lock "${target_db:-}"
      return 0
    fi
    cutover_phase="COMPLETED"
    trap - EXIT INT TERM

    local rollback_had_error=0

    # If cutover reached quarantine or promotion, execute deterministic reconciliation and rollback
    case "${cur_phase}" in
      DB_PROMOTED|PROMOTING_STORAGE|QUARANTINED|QUARANTINING_DB|QUARANTINING_STORAGE|PROMOTING_DB)
        echo "⚠️ RESTORE FAILED/INTERRUPTED! Initiating automatic rollback and reconciling database catalog..." >&2
        if ! reconcile_and_rollback_database "${target_db:-}" "${staging_db:-}" "${rollback_db:-}" "${target_db_exists:-0}" "${staging_db_oid:-NONE}" "${rollback_db_oid:-NONE}"; then
          rollback_had_error=1
        fi
        if [ "${rollback_had_error}" -eq 0 ]; then
          local clean_target=0
          [ "${cur_phase}" = "PROMOTING_STORAGE" ] && clean_target=1
          if [ "${target_storage_exists:-0}" -eq 1 ] && [ -n "${rollback_storage:-}" ] && [ -d "${rollback_storage:-}" ]; then
            if ! reinstate_quarantined_storage "${target_storage:-}" "${rollback_storage}" "${target_storage_is_mountpoint:-0}" "${clean_target}"; then
              rollback_had_error=1
            fi
          fi
          echo "    ✅ Target database and storage rolled back to pre-restore generation." >&2
        else
          echo "❌ CRITICAL SAFETY GUARD: Database reconciliation failed! Preserving quarantine storage to prevent generation mismatch." >&2
        fi
        ;;
      STAGING|STAGED_VALIDATED)
        # Pre-restore targets were never touched
        ;;
      *)
        ;;
    esac

    # Clean up staging database and files
    rm -f "${tmp_decrypted_db:-}" "${tmp_decrypted_storage:-}" "${tmp_decrypted_manifest:-}"
    if [ -n "${staging_db:-}" ]; then
      case "${cur_phase}" in
        STAGING|STAGED_VALIDATED)
          psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
            "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${staging_db}' AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
          psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
            "DROP DATABASE IF EXISTS \"${staging_db}\";" >/dev/null 2>&1 || true
          ;;
      esac
    fi
    if [ -n "${staging_storage:-}" ] && [ -d "${staging_storage}" ]; then
      if [ "${rollback_had_error}" -eq 0 ]; then
        rm -rf "${staging_storage}"
      else
        echo "⚠️ WARNING: Staging storage preserved at '${staging_storage}' because rollback encountered errors." >&2
      fi
    fi

    # Clean up temporary state files
    rm -f "${state_file:-}.tmp."* 2>/dev/null || true

    # Only remove state file if automatic rollback succeeded without errors
    if [ "${rollback_had_error}" -eq 0 ]; then
      rm -f "${state_file:-}"
    else
      echo "⚠️ WARNING: Automatic rollback encountered errors! State file preserved at '${state_file:-}' for manual inspection." >&2
    fi

    release_cutover_lock "${target_db:-}"
  }

  trap 'cleanup_restore_tmp' EXIT
  trap 'cleanup_restore_tmp; exit 130' INT
  trap 'cleanup_restore_tmp; exit 143' TERM

  # --- SAFEGUARD 7: Cryptographic Manifest Verification ---
  # Discover manifest file if not explicitly passed
  if [ -z "${manifest_enc_file}" ]; then
    local archive_dir
    archive_dir="$(dirname "${db_enc_file}")"
    local db_basename
    db_basename="$(basename "${db_enc_file}")"
    if [[ "${db_basename}" =~ carty_backup_([0-9]{8}_[0-9]{6}) ]]; then
      local ts="${BASH_REMATCH[1]}"
      if [ -f "${archive_dir}/carty_manifest_${ts}.json.enc" ]; then
        manifest_enc_file="${archive_dir}/carty_manifest_${ts}.json.enc"
      fi
    fi
  fi

  if [ -n "${manifest_enc_file}" ] && [ -f "${manifest_enc_file}" ]; then
    tmp_decrypted_manifest="${BACKUP_DIR}/tmp_restore_manifest_$$.json"
    echo "--> [Pre-Restore Gate] Decrypting and verifying cryptographic manifest (${manifest_enc_file})..."

    if ! ruby "${CRYPTO_SCRIPT}" decrypt "${manifest_enc_file}" "${tmp_decrypted_manifest}"; then
      cleanup_restore_tmp
      echo "❌ ERROR: Manifest decryption failed! Key mismatch or corrupted manifest tag." >&2
      return 1
    fi

    if ! ruby "${MANIFEST_SCRIPT}" verify-encrypted "${tmp_decrypted_manifest}" "${db_enc_file}" "${storage_enc_file}"; then
      cleanup_restore_tmp
      echo "❌ CRITICAL SAFETY ERROR: Encrypted archives do not match manifest! Possible tampering or archive swap. Aborting restore." >&2
      return 1
    fi
    echo "    ✅ Manifest gate passed: all ciphertext digests, AEAD tags, and key fingerprint confirmed."

    # Backup Replay & Age Verification Gate
    local manifest_ts
    manifest_ts="$(ruby -rjson -e 'puts (JSON.parse(File.read(ARGV[0]))["created_at_utc"] || JSON.parse(File.read(ARGV[0]))["timestamp"] rescue "")' "${tmp_decrypted_manifest}")"
    if [ -n "${MAX_BACKUP_AGE_HOURS:-}" ] && [ -z "${manifest_ts}" ]; then
      if [ "${ALLOW_STALE_RESTORE:-no}" != "yes" ]; then
        cleanup_restore_tmp
        echo "❌ BACKUP REPLAY / AGE GATE FAILED: Manifest is missing created_at_utc/timestamp, cannot verify MAX_BACKUP_AGE_HOURS=${MAX_BACKUP_AGE_HOURS}h." >&2
        echo "       Provide ALLOW_STALE_RESTORE=yes to override if restoring an older disaster-recovery backup." >&2
        return 1
      fi
    fi

    if [ -n "${manifest_ts}" ]; then
      local manifest_epoch current_epoch age_hours
      manifest_epoch="$(ruby -rtime -e 'puts (Time.parse(ARGV[0]).to_i rescue 0)' "${manifest_ts}")"
      current_epoch="$(date +%s)"
      if [ "${manifest_epoch}" -le 0 ]; then
        if [ -n "${MAX_BACKUP_AGE_HOURS:-}" ] && [ "${ALLOW_STALE_RESTORE:-no}" != "yes" ]; then
          cleanup_restore_tmp
          echo "❌ BACKUP REPLAY / AGE GATE FAILED: Manifest timestamp '${manifest_ts}' is invalid, cannot verify MAX_BACKUP_AGE_HOURS=${MAX_BACKUP_AGE_HOURS}h." >&2
          echo "       Provide ALLOW_STALE_RESTORE=yes to override if restoring an older disaster-recovery backup." >&2
          return 1
        fi
      elif [ "${manifest_epoch}" -gt "$((current_epoch + 300))" ]; then
        if [ -n "${MAX_BACKUP_AGE_HOURS:-}" ] && [ "${ALLOW_STALE_RESTORE:-no}" != "yes" ]; then
          cleanup_restore_tmp
          echo "❌ BACKUP REPLAY / AGE GATE FAILED: Manifest timestamp '${manifest_ts}' is in the future (> 300s clock skew)." >&2
          echo "       Provide ALLOW_STALE_RESTORE=yes to override if restoring an older disaster-recovery backup." >&2
          return 1
        else
          echo "⚠️ WARNING: Proceeding with restore of future-dated backup created at ${manifest_ts}."
        fi
      else
        age_hours="$(( (current_epoch - manifest_epoch) / 3600 ))"
        if [ -n "${MAX_BACKUP_AGE_HOURS:-}" ] && [ "${age_hours}" -gt "${MAX_BACKUP_AGE_HOURS}" ]; then
          if [ "${ALLOW_STALE_RESTORE:-no}" != "yes" ]; then
            cleanup_restore_tmp
            echo "❌ BACKUP REPLAY / AGE GATE FAILED: Backup is ${age_hours} hours old, which exceeds MAX_BACKUP_AGE_HOURS=${MAX_BACKUP_AGE_HOURS}h." >&2
            echo "       Provide ALLOW_STALE_RESTORE=yes to override if restoring an older disaster-recovery backup." >&2
            return 1
          else
            echo "⚠️ WARNING: Proceeding with restore of older backup (${age_hours}h old) due to ALLOW_STALE_RESTORE=yes."
          fi
        elif [ "${age_hours}" -gt 72 ]; then
          echo "⚠️ OPERATIONAL NOTICE: Restoring older backup created at ${manifest_ts} (${age_hours} hours old)."
        fi
      fi
    fi
  else
    if [ "${ALLOW_UNVERIFIED_RESTORE:-no}" != "yes" ]; then
      cleanup_restore_tmp
      echo "❌ REFUSING RESTORE: No cryptographic manifest found for archive set." >&2
      echo "       Manifest verification guarantees archives belong to the same point-in-time and have not been substituted." >&2
      echo "       To force restore of legacy unmanifested backups, set ALLOW_UNVERIFIED_RESTORE=yes." >&2
      return 1
    else
      echo "⚠️ WARNING: Proceeding with legacy unverified restore (ALLOW_UNVERIFIED_RESTORE=yes)."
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

  # Decrypt database archive
  echo "--> Decrypting and authenticating database archive..."
  if ! ruby "${CRYPTO_SCRIPT}" decrypt "${db_enc_file}" "${tmp_decrypted_db}"; then
    cleanup_restore_tmp
    echo "❌ ERROR: Database decryption failed! Integrity tag mismatch or wrong key." >&2
    return 1
  fi

  # Verify plaintext database checksum against manifest if manifest was present
  if [ -n "${tmp_decrypted_manifest}" ] && [ -f "${tmp_decrypted_manifest}" ]; then
    if ! ruby "${MANIFEST_SCRIPT}" verify-decrypted "${tmp_decrypted_manifest}" "${tmp_decrypted_db}"; then
      cleanup_restore_tmp
      echo "❌ ERROR: Database plaintext checksum mismatch against manifest! Aborting." >&2
      return 1
    fi
  fi

  # If storage archive was provided, decrypt and authenticate it BEFORE touching any database
  if [ -n "${storage_enc_file}" ]; then
    echo "--> Decrypting and authenticating storage archive..."
    if ! ruby "${CRYPTO_SCRIPT}" decrypt "${storage_enc_file}" "${tmp_decrypted_storage}"; then
      cleanup_restore_tmp
      echo "❌ ERROR: Storage decryption failed! Integrity tag mismatch or wrong key." >&2
      return 1
    fi

    # Verify plaintext storage checksum against manifest if manifest was present
    if [ -n "${tmp_decrypted_manifest}" ] && [ -f "${tmp_decrypted_manifest}" ]; then
      if ! ruby "${MANIFEST_SCRIPT}" verify-decrypted "${tmp_decrypted_manifest}" "" "${tmp_decrypted_storage}"; then
        cleanup_restore_tmp
        echo "❌ ERROR: Storage plaintext checksum mismatch against manifest! Aborting." >&2
        return 1
      fi
    fi
  fi

  # Provision isolated staging database
  echo "--> Preparing isolated staging database: ${staging_db}..."
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
    -c "DROP DATABASE IF EXISTS \"${staging_db}\";" >/dev/null 2>&1 || true
  if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres \
    -c "CREATE DATABASE \"${staging_db}\";" >/dev/null 2>&1; then
    echo "❌ ERROR: Failed to create staging database '${staging_db}' on ${DB_HOST}:${DB_PORT}." >&2
    cleanup_restore_tmp
    return 1
  fi

  staging_db_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
    "SELECT oid FROM pg_database WHERE datname='${staging_db}';" 2>/dev/null || echo "")"
  if [ -z "${staging_db_oid}" ]; then
    echo "❌ ERROR: Failed to query OID for staging database '${staging_db}'." >&2
    cleanup_restore_tmp
    return 1
  fi

  echo "--> Restoring database schema and records into staging database via pg_restore..."
  local pg_restore_exit=0
  pg_restore -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" \
    --no-owner --no-privileges "${tmp_decrypted_db}" || pg_restore_exit=$?

  if [ ${pg_restore_exit} -gt 1 ]; then
    echo "❌ ERROR: pg_restore failed with fatal error (exit code ${pg_restore_exit})!" >&2
    cleanup_restore_tmp
    return 1
  fi

  # Extract storage into isolated staging directory if storage archive was provided
  if [ -n "${storage_enc_file}" ]; then
    echo "--> Extracting Active Storage files into staging directory ${staging_storage}..."
    rm -rf "${staging_storage}"
    mkdir -p "${staging_storage}"
    if ! tar -xzf "${tmp_decrypted_storage}" -C "${staging_storage}"; then
      echo "❌ ERROR: Failed to extract storage archive to staging directory ${staging_storage}!" >&2
      cleanup_restore_tmp
      return 1
    fi
    echo "    ✅ Storage extracted into staging directory."
  fi

  # --- Post-Restore Completeness & Integrity Verification Gates ---
  echo "--> [Post-Restore Gate] Performing deep database & storage integrity verification..."

  # 1. Table count check
  local table_count
  table_count="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -c \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema='public';" 2>/dev/null || echo "0")"

  if [ -z "${table_count}" ] || [ "${table_count}" -eq 0 ]; then
    echo "❌ CRITICAL RESTORE FAILURE: Database restore produced 0 tables in staging database '${staging_db}'!" >&2
    cleanup_restore_tmp
    return 1
  fi

  if [ -n "${tmp_decrypted_manifest}" ] && [ -f "${tmp_decrypted_manifest}" ]; then
    local expected_tables
    expected_tables="$(ruby -rjson -e 'puts (JSON.parse(File.read(ARGV[0])).dig("database", "table_count") || 0)' "${tmp_decrypted_manifest}" 2>/dev/null || echo "0")"
    if [ "${expected_tables}" -gt 0 ] && [ "${table_count}" -lt "${expected_tables}" ]; then
      echo "❌ CRITICAL RESTORE FAILURE: Restored table count (${table_count}) is less than manifest expected count (${expected_tables})! Incomplete restore." >&2
      cleanup_restore_tmp
      return 1
    fi

    # 2. Schema migration check
    local expected_migration
    expected_migration="$(ruby -rjson -e 'puts (JSON.parse(File.read(ARGV[0])).dig("database", "latest_migration") || "")' "${tmp_decrypted_manifest}" 2>/dev/null || echo "")"
    if [ -n "${expected_migration}" ] && [ "${expected_migration}" != "unknown" ]; then
      local actual_migration
      actual_migration="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -c \
        "SELECT version FROM schema_migrations ORDER BY version DESC LIMIT 1;" 2>/dev/null || echo "")"
      if [ "${actual_migration}" != "${expected_migration}" ]; then
        echo "❌ CRITICAL RESTORE FAILURE: Schema migration mismatch! Expected '${expected_migration}', got '${actual_migration}'." >&2
        cleanup_restore_tmp
        return 1
      fi
      echo "    ✅ Verified schema migration version: ${actual_migration}"
    fi
  fi
  echo "    ✅ Database table count verified: ${table_count} tables present."

  # 3. Active Storage referential integrity and blob disk presence
  local has_blobs_tbl
  has_blobs_tbl="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -c \
    "SELECT to_regclass('public.active_storage_blobs');" 2>/dev/null || echo "")"

  if [ -n "${has_blobs_tbl}" ] && [ "${has_blobs_tbl}" != "" ]; then
    local orphaned_att
    orphaned_att="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -c \
      "SELECT count(*) FROM active_storage_attachments a LEFT JOIN active_storage_blobs b ON a.blob_id = b.id WHERE b.id IS NULL;" 2>/dev/null || echo "0")"
    if [ "${orphaned_att}" -gt 0 ]; then
      echo "❌ CRITICAL INTEGRITY ERROR: Restored database contains ${orphaned_att} orphaned active_storage_attachments referencing missing blobs!" >&2
      cleanup_restore_tmp
      return 1
    fi

    if [ -n "${storage_enc_file}" ]; then
      echo "--> [Post-Restore Gate] Exhaustively verifying all Active Storage blobs against staging disk..."
      local has_byte_size
      has_byte_size="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -c \
        "SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='active_storage_blobs' AND column_name='byte_size';" 2>/dev/null || echo "0")"
      local query="SELECT key, 0 FROM active_storage_blobs;"
      if [ "${has_byte_size}" = "1" ]; then
        query="SELECT key, coalesce(byte_size, 0) FROM active_storage_blobs;"
      fi
      if ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${staging_db}" -t -A -F "|" -c \
        "${query}" | ruby "${MANIFEST_SCRIPT}" verify-blobs "${staging_storage}"; then
        echo "❌ CRITICAL RESTORE FAILURE: Active Storage blob disk verification failed! Active Storage blob(s) referenced in database are missing from restored storage directory!" >&2
        cleanup_restore_tmp
        return 1
      fi
    fi
  fi

  # --- Step: Promotion of Validated Staging to Target ---
  echo "--> Staging validation successful. Entering cutover promotion sequence..."
  record_cutover_state "STAGED_VALIDATED"

  rollback_db="${target_db}_prerestore_$$"
  if [ -n "${target_storage}" ]; then
    if [ "${target_storage_is_mountpoint}" -eq 1 ]; then
      rollback_storage="${target_storage}/.prerestore_$$"
    else
      rollback_storage="${target_storage}_prerestore_$$"
    fi
  fi

  # 1. Terminate connections and quarantine existing target database
  if [ "${target_db_exists}" -eq 1 ]; then
    echo "--> Quarantining pre-restore target database to ${rollback_db}..."
    record_cutover_state "QUARANTINING_DB"
    psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${target_db}' AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
    if [ "${TEST_SIMULATE_QUARANTINE_FAILURE:-}" = "yes" ] || ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
      "ALTER DATABASE \"${target_db}\" RENAME TO \"${rollback_db}\";" >/dev/null 2>&1; then
      echo "❌ CRITICAL PROMOTION ERROR: Failed to rename existing target database to rollback quarantine!" >&2
      cleanup_restore_tmp
      return 1
    fi
  fi

  # 2. Quarantine existing target storage directory
  if [ "${target_storage_exists}" -eq 1 ]; then
    echo "--> Quarantining pre-restore target storage to ${rollback_storage}..."
    record_cutover_state "QUARANTINING_STORAGE"
    if ! quarantine_storage_dir "${target_storage}" "${rollback_storage}" "${target_storage_is_mountpoint}"; then
      echo "❌ CRITICAL PROMOTION ERROR: Failed to move existing target storage to rollback quarantine!" >&2
      cleanup_restore_tmp
      return 1
    fi
  fi

  record_cutover_state "QUARANTINED"

  # 3. Promote staging database to target database
  echo "--> Promoting staging database ${staging_db} to target: ${target_db}..."
  record_cutover_state "PROMOTING_DB"
  psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
    "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${staging_db}' AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
  if [ "${TEST_SIMULATE_DB_PROMOTION_FAILURE:-}" = "yes" ] || ! psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
    "ALTER DATABASE \"${staging_db}\" RENAME TO \"${target_db}\";" >/dev/null 2>&1; then
    echo "❌ CRITICAL PROMOTION ERROR: Failed to rename staging database to ${target_db}!" >&2
    cleanup_restore_tmp
    return 1
  fi

  # Test Hook: Interruption / crash simulation during PROMOTING_DB (after rename, before DB_PROMOTED state write)
  if [ "${TEST_SIMULATE_CRASH_DURING_PROMOTING_DB:-}" = "yes" ]; then
    echo "--> [TEST SIMULATION] Simulating crash (kill -9) during PROMOTING_DB (after rename, before state write)..."
    kill -9 $$
  fi
  if [ -n "${TEST_SIMULATE_SIGNAL_DURING_PROMOTING_DB:-}" ]; then
    echo "--> [TEST SIMULATION] Raising signal ${TEST_SIMULATE_SIGNAL_DURING_PROMOTING_DB} during PROMOTING_DB (after rename, before state write)..."
    kill -s "${TEST_SIMULATE_SIGNAL_DURING_PROMOTING_DB}" $$
  fi

  if ! record_cutover_state "DB_PROMOTED"; then
    echo "❌ CRITICAL PROMOTION ERROR: Failed to persist DB_PROMOTED cutover state!" >&2
    cleanup_restore_tmp
    return 1
  fi

  # Test Hook: Interruption / crash simulation after DB promotion
  if [ -n "${TEST_SIMULATE_SIGNAL_AFTER_DB_PROMOTION:-}" ]; then
    echo "--> [TEST SIMULATION] Raising signal ${TEST_SIMULATE_SIGNAL_AFTER_DB_PROMOTION} after DB promotion..."
    kill -s "${TEST_SIMULATE_SIGNAL_AFTER_DB_PROMOTION}" $$
  fi
  if [ "${TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION:-}" = "yes" ]; then
    echo "--> [TEST SIMULATION] Simulating crash (kill -9) after DB promotion..."
    kill -9 $$
  fi

  # 4. Promote staging storage directory to target storage directory
  if [ -n "${storage_enc_file}" ]; then
    echo "--> Promoting staging storage directory to target: ${target_storage}..."
    record_cutover_state "PROMOTING_STORAGE"
    if [ "${TEST_SIMULATE_STORAGE_PROMOTION_FAILURE:-}" = "yes" ] || ! promote_storage_dir "${staging_storage}" "${target_storage}" "${target_storage_is_mountpoint}"; then
      echo "❌ CRITICAL PROMOTION ERROR: Failed to move staging storage directory to ${target_storage}!" >&2
      cleanup_restore_tmp
      return 1
    fi
    record_cutover_state "STORAGE_PROMOTED"
  fi

  record_cutover_state "CUTOVER_COMMITTED"
  echo "    ✅ Cutover committed: database and storage match newly restored backup generation."

  # 5. Purge rollback quarantine now that cutover is 100% committed
  echo "--> Purging pre-restore rollback quarantine..."
  record_cutover_state "PURGING_ROLLBACK"
  if [ "${target_db_exists}" -eq 1 ] && [ -n "${rollback_db}" ]; then
    psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${rollback_db}' AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
    psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
      "DROP DATABASE IF EXISTS \"${rollback_db}\";" >/dev/null 2>&1 || {
      echo "⚠️ WARNING: Failed to drop rollback database '${rollback_db}'. Please drop manually." >&2
    }
  fi
  if [ "${target_storage_exists}" -eq 1 ] && [ -n "${rollback_storage}" ] && [ -d "${rollback_storage}" ]; then
    purge_quarantined_storage "${rollback_storage}" "${target_storage}" "${target_storage_is_mountpoint}" || {
      echo "⚠️ WARNING: Failed to remove rollback storage '${rollback_storage}'. Please remove manually." >&2
    }
  fi

  rm -f "${tmp_decrypted_db:-}" "${tmp_decrypted_storage:-}" "${tmp_decrypted_manifest:-}" "${state_file}"
  rm -f "${state_file}.tmp."* 2>/dev/null || true
  staging_db=""
  staging_storage=""
  rollback_db=""
  rollback_storage=""
  cutover_phase="COMPLETED"
  release_cutover_lock "${target_db}"
  trap - EXIT INT TERM

  echo "========================================================================"
  echo " [Carty Restore] Restore operation 100% SUCCESSFUL"
  echo "========================================================================"
}


# ------------------------------------------------------------------------------
# 5. Action: Remote Backup Retrieval (Download from S3)
# ------------------------------------------------------------------------------
run_download() {
  local target_ts="${1:-latest}"
  local dest_dir="${2:-${BACKUP_DIR}}"

  if paths_overlap "${dest_dir}" "${STORAGE_DIR}" || ([ -n "${TARGET_STORAGE_DIR:-}" ] && paths_overlap "${dest_dir}" "${TARGET_STORAGE_DIR}"); then
    echo "❌ CRITICAL SAFETY GUARD: Destination directory '${dest_dir}' overlaps storage directory!" >&2
    return 1
  fi

  mkdir -p "${dest_dir}"

  if [ "${target_ts}" = "latest" ]; then
    echo "--> Discovering latest backup timestamp in S3..."
    target_ts="$(ruby "${S3_PROVIDER_SCRIPT}" latest-timestamp)"
    echo "    Found latest backup timestamp: ${target_ts}"
  fi

  echo "--> Downloading backup set for timestamp '${target_ts}' into ${dest_dir}..."
  ruby "${S3_PROVIDER_SCRIPT}" download-set "${target_ts}" "${dest_dir}"
}

# ------------------------------------------------------------------------------
# 6. Action: Remote Restore (Download + Manifest Verification + Restore)
# ------------------------------------------------------------------------------
run_restore_remote() {
  local target_ts="${1:-latest}"
  local dl_dir="${BACKUP_DIR}/remote_restore_${target_ts}_$$"

  mkdir -p "${dl_dir}"
  cleanup_dl() {
    rm -rf "${dl_dir}"
  }
  trap cleanup_dl EXIT INT TERM

  echo "--> Initiating remote restore for timestamp '${target_ts}'..."
  if ! run_download "${target_ts}" "${dl_dir}"; then
    cleanup_dl
    echo "❌ ERROR: Remote download failed for timestamp '${target_ts}'." >&2
    return 1
  fi

  local db_enc storage_enc manifest_enc
  db_enc="$(find "${dl_dir}" -name "carty_backup_*.sql.gz.enc" | head -n 1 || true)"
  storage_enc="$(find "${dl_dir}" -name "carty_storage_*.tar.gz.enc" | head -n 1 || true)"
  manifest_enc="$(find "${dl_dir}" -name "carty_manifest_*.json.enc" | head -n 1 || true)"

  if [ -z "${db_enc}" ]; then
    cleanup_dl
    echo "❌ ERROR: Downloaded set does not contain database archive!" >&2
    return 1
  fi

  local restore_exit=0
  run_restore "${db_enc}" "${storage_enc}" "${manifest_enc}" || restore_exit=$?

  cleanup_dl
  trap - EXIT INT TERM

  return ${restore_exit}
}

# ------------------------------------------------------------------------------
# 7. Action: Interrupted Multipart Upload Cleanup
# ------------------------------------------------------------------------------
run_cleanup_multiparts() {
  local older_than="${1:-86400}"
  ruby "${S3_PROVIDER_SCRIPT}" cleanup-multiparts "${older_than}"
}

# ------------------------------------------------------------------------------
# 8. Action: Cutover Crash Recovery and Rollback
# ------------------------------------------------------------------------------
run_status_cutover() {
  local target_ref="${1:-}"
  local state_files=""

  if [ -n "${target_ref}" ]; then
    if [ -f "${target_ref}" ]; then
      state_files="${target_ref}"
    elif [ -f "${BACKUP_DIR}/.restore_cutover_${target_ref}.state" ]; then
      state_files="${BACKUP_DIR}/.restore_cutover_${target_ref}.state"
    else
      echo "❌ ERROR: No state file found for target '${target_ref}' (checked exact path and ${BACKUP_DIR}/.restore_cutover_${target_ref}.state)." >&2
      return 1
    fi
  else
    state_files="$(find "${BACKUP_DIR}" -maxdepth 1 -name ".restore_cutover_*.state" 2>/dev/null || true)"
    if [ -z "${state_files}" ]; then
      echo "No active or interrupted cutover state files found in ${BACKUP_DIR}."
      return 0
    fi
  fi

  for sf in ${state_files}; do
    echo "========================================================================"
    echo " [Cutover Status Inspection]"
    echo " State File: ${sf}"
    echo "========================================================================"
    if ! validate_and_parse_state_file "${sf}"; then
      echo "⚠️ WARNING: State file validation failed. Review contents manually above." >&2
      continue
    fi

    local db_tgt_status db_stg_status db_rb_status
    local db_tgt_oid db_stg_oid db_rb_oid
    db_tgt_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
      "SELECT oid FROM pg_database WHERE datname='${PARSED_TARGET_DB}';" 2>/dev/null || echo "")"
    db_stg_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
      "SELECT oid FROM pg_database WHERE datname='${PARSED_STAGING_DB}';" 2>/dev/null || echo "")"
    db_rb_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
      "SELECT oid FROM pg_database WHERE datname='${PARSED_ROLLBACK_DB}';" 2>/dev/null || echo "")"

    [ -n "${db_tgt_oid}" ] && db_tgt_status="PRESENT (OID: ${db_tgt_oid})" || db_tgt_status="ABSENT"
    [ -n "${db_stg_oid}" ] && db_stg_status="PRESENT (OID: ${db_stg_oid})" || db_stg_status="ABSENT"
    [ -n "${db_rb_oid}" ] && db_rb_status="PRESENT (OID: ${db_rb_oid})" || db_rb_status="ABSENT"

    local str_tgt_status="ABSENT" str_stg_status="ABSENT" str_rb_status="ABSENT"
    [ -n "${PARSED_TARGET_STORAGE}" ] && [ "${PARSED_TARGET_STORAGE}" != "NONE" ] && [ -d "${PARSED_TARGET_STORAGE}" ] && str_tgt_status="PRESENT"
    [ -n "${PARSED_STAGING_STORAGE}" ] && [ "${PARSED_STAGING_STORAGE}" != "NONE" ] && [ -d "${PARSED_STAGING_STORAGE}" ] && str_stg_status="PRESENT"
    [ -n "${PARSED_ROLLBACK_STORAGE}" ] && [ "${PARSED_ROLLBACK_STORAGE}" != "NONE" ] && [ -d "${PARSED_ROLLBACK_STORAGE}" ] && str_rb_status="PRESENT"

    echo "Recorded State:        ${PARSED_STATE} (version ${PARSED_VERSION:-1.0})"
    echo "Timestamp:             ${PARSED_TIMESTAMP:-unknown} (PID: ${PARSED_PID:-unknown})"
    echo "Target Database:       ${PARSED_TARGET_DB} [${db_tgt_status}] (existed: ${PARSED_TARGET_DB_EXISTS})"
    echo "Staging Database:      ${PARSED_STAGING_DB} [${db_stg_status}] (expected OID: ${PARSED_STAGING_DB_OID:-NONE})"
    echo "Rollback Database:     ${PARSED_ROLLBACK_DB} [${db_rb_status}] (expected OID: ${PARSED_ROLLBACK_DB_OID:-NONE})"
    echo "Target Storage:        ${PARSED_TARGET_STORAGE:-NONE} [${str_tgt_status}] (existed: ${PARSED_TARGET_STORAGE_EXISTS})"
    echo "Staging Storage:       ${PARSED_STAGING_STORAGE:-NONE} [${str_stg_status}]"
    echo "Rollback Storage:      ${PARSED_ROLLBACK_STORAGE:-NONE} [${str_rb_status}]"

    echo "------------------------------------------------------------------------"
    echo "Recommended Action:"
    case "${PARSED_STATE}" in
      DB_PROMOTED|PROMOTING_STORAGE)
        echo "  - Rollback required: Promoted database must be reversed and quarantine reinstated."
        echo "  - Command: ${SCRIPT_NAME} rollback-cutover \"${PARSED_TARGET_DB}\""
        ;;
      QUARANTINED|QUARANTINING_DB|QUARANTINING_STORAGE|PROMOTING_DB)
        if [ "${PARSED_STATE}" = "PROMOTING_DB" ] && [ -n "${db_tgt_oid}" ] && [ "${db_tgt_oid}" = "${PARSED_STAGING_DB_OID:-NONE}" ]; then
          echo "  - Promotion state: Database rename completed in PostgreSQL prior to crash."
          echo "  - Action required: Rollback will reverse promoted database and reinstate quarantine."
        else
          echo "  - Rollback required: Reconciles database generation against PostgreSQL catalog and reinstates pre-restore state."
        fi
        echo "  - Command: ${SCRIPT_NAME} rollback-cutover \"${PARSED_TARGET_DB}\""
        ;;
      STORAGE_PROMOTED|CUTOVER_COMMITTED|PURGING_ROLLBACK)
        echo "  - Cutover committed successfully. Rollback quarantine artifacts can be purged."
        echo "  - Command: ${SCRIPT_NAME} rollback-cutover \"${PARSED_TARGET_DB}\""
        ;;
      STAGING|STAGED_VALIDATED)
        echo "  - Targets were untouched. Staging temporary database and files can be dropped."
        echo "  - Command: ${SCRIPT_NAME} rollback-cutover \"${PARSED_TARGET_DB}\""
        ;;
      *)
        echo "  - Unknown or ambiguous state. Manual database and filesystem review required."
        ;;
    esac
    echo "========================================================================"
  done
  return 0
}

run_rollback_cutover() {
  local is_status=0
  local is_all=0
  local is_force=0
  local target_ref=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --status|-s)
        is_status=1
        shift
        ;;
      --all)
        is_all=1
        shift
        ;;
      --force|-y)
        is_force=1
        shift
        ;;
      *)
        if [ -z "${target_ref}" ]; then
          target_ref="$1"
        fi
        shift
        ;;
    esac
  done

  if [ "${is_status}" -eq 1 ]; then
    run_status_cutover "${target_ref}"
    return $?
  fi

  if [ -z "${target_ref}" ]; then
    local found_states
    found_states="$(find "${BACKUP_DIR}" -maxdepth 1 -name ".restore_cutover_*.state" 2>/dev/null || true)"
    if [ -z "${found_states}" ]; then
      echo "No active or interrupted cutover state files found in ${BACKUP_DIR}."
      return 0
    fi

    if [ "${is_all}" -eq 1 ]; then
      if [ "${is_force}" -ne 1 ]; then
        echo "⚠️ WARNING: You are requesting rollback on ALL discovered state files in ${BACKUP_DIR}:"
        for sf in ${found_states}; do
          echo "    - ${sf}"
        done
        echo "To execute, run with: ${SCRIPT_NAME} rollback-cutover --all --force"
        return 1
      fi
      for sf in ${found_states}; do
        echo "--> Processing rollback for: ${sf}"
        run_rollback_cutover --force "${sf}"
      done
      return 0
    else
      echo "❌ ERROR: Multiple or unconfirmed cutover state files exist in ${BACKUP_DIR}:" >&2
      for sf in ${found_states}; do
        echo "    - ${sf}" >&2
      done
      echo "       To roll back a specific database, specify the target DB or state file:" >&2
      echo "         ${SCRIPT_NAME} rollback-cutover <target_db>" >&2
      echo "         ${SCRIPT_NAME} rollback-cutover <state_file_path>" >&2
      echo "       To inspect status without mutating, run:" >&2
      echo "         ${SCRIPT_NAME} rollback-cutover --status" >&2
      echo "       To roll back ALL discovered state files, pass:" >&2
      echo "         ${SCRIPT_NAME} rollback-cutover --all --force" >&2
      return 1
    fi
  fi

  local state_file=""
  if [ -f "${target_ref}" ]; then
    state_file="${target_ref}"
  elif [ -f "${BACKUP_DIR}/.restore_cutover_${target_ref}.state" ]; then
    state_file="${BACKUP_DIR}/.restore_cutover_${target_ref}.state"
  else
    echo "❌ ERROR: State file not found for target '${target_ref}' (checked exact path and ${BACKUP_DIR}/.restore_cutover_${target_ref}.state)." >&2
    return 1
  fi

  echo "========================================================================"
  echo " [Carty Restore] Executing Cutover Rollback from State File"
  echo " State File: ${state_file}"
  echo "========================================================================"

  if ! validate_and_parse_state_file "${state_file}"; then
    echo "❌ CRITICAL SAFETY ERROR: State file validation failed. Refusing to execute rollback." >&2
    echo "       The state file has been preserved at '${state_file}' for manual investigation." >&2
    return 1
  fi

  # Acquire mutual exclusion concurrency lock
  if ! acquire_cutover_lock "${PARSED_TARGET_DB}"; then
    return 1
  fi

  cleanup_rb_lock() {
    release_cutover_lock "${PARSED_TARGET_DB}"
  }
  trap cleanup_rb_lock EXIT INT TERM

  echo "Recorded State:           ${PARSED_STATE} (version ${PARSED_VERSION:-1.0})"
  echo "Target Database:          ${PARSED_TARGET_DB} (existed: ${PARSED_TARGET_DB_EXISTS})"
  echo "Rollback Database:        ${PARSED_ROLLBACK_DB} (expected OID: ${PARSED_ROLLBACK_DB_OID:-NONE})"
  echo "Staging Database:         ${PARSED_STAGING_DB} (expected OID: ${PARSED_STAGING_DB_OID:-NONE})"
  echo "Target Storage:           ${PARSED_TARGET_STORAGE} (existed: ${PARSED_TARGET_STORAGE_EXISTS})"
  echo "Rollback Storage:         ${PARSED_ROLLBACK_STORAGE}"
  echo "Staging Storage:          ${PARSED_STAGING_STORAGE}"

  local rb_storage_is_mountpoint="${PARSED_TARGET_STORAGE_IS_MOUNTPOINT:-0}"
  if [ "${rb_storage_is_mountpoint}" != "1" ] && [ -n "${PARSED_TARGET_STORAGE}" ] && [ -n "${PARSED_ROLLBACK_STORAGE}" ]; then
    if [ "$(dirname "${PARSED_ROLLBACK_STORAGE}")" = "${PARSED_TARGET_STORAGE}" ]; then
      rb_storage_is_mountpoint=1
    fi
  fi

  local rb_error=0

  case "${PARSED_STATE}" in
    QUARANTINED|QUARANTINING_DB|QUARANTINING_STORAGE|PROMOTING_DB|DB_PROMOTED|PROMOTING_STORAGE)
      echo "--> Reconciling database and restoring quarantined targets..."
      if ! reconcile_and_rollback_database "${PARSED_TARGET_DB}" "${PARSED_STAGING_DB}" "${PARSED_ROLLBACK_DB}" "${PARSED_TARGET_DB_EXISTS}" "${PARSED_STAGING_DB_OID}" "${PARSED_ROLLBACK_DB_OID}"; then
        rb_error=1
      fi

      if [ "${rb_error}" -eq 0 ]; then
        local clean_target=0
        [ "${PARSED_STATE}" = "PROMOTING_STORAGE" ] && clean_target=1
        if [ "${PARSED_TARGET_STORAGE_EXISTS}" = "1" ] && [ -n "${PARSED_ROLLBACK_STORAGE}" ] && [ "${PARSED_ROLLBACK_STORAGE}" != "NONE" ] && [ -d "${PARSED_ROLLBACK_STORAGE}" ]; then
          echo "--> Restoring original storage directory from rollback quarantine..."
          if ! reinstate_quarantined_storage "${PARSED_TARGET_STORAGE}" "${PARSED_ROLLBACK_STORAGE}" "${rb_storage_is_mountpoint}" "${clean_target}"; then
            echo "❌ ERROR: Failed to restore rollback storage directory!" >&2
            rb_error=1
          fi
        fi
      else
        echo "❌ CRITICAL SAFETY GUARD: Database reconciliation failed! Skipping storage reinstatement to prevent split-brain state." >&2
      fi
      ;;

    STORAGE_PROMOTED|CUTOVER_COMMITTED|PURGING_ROLLBACK)
      echo "--> Cutover was already committed. Purging remaining rollback artifacts..."
      if [ -n "${PARSED_ROLLBACK_DB}" ]; then
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${PARSED_ROLLBACK_DB}\";" >/dev/null 2>&1 || true
      fi
      if [ -n "${PARSED_ROLLBACK_STORAGE}" ] && [ "${PARSED_ROLLBACK_STORAGE}" != "NONE" ] && [ -d "${PARSED_ROLLBACK_STORAGE}" ]; then
        purge_quarantined_storage "${PARSED_ROLLBACK_STORAGE}" "${PARSED_TARGET_STORAGE}" "${rb_storage_is_mountpoint}" || true
      fi
      ;;

    STAGING|STAGED_VALIDATED)
      echo "--> Restore was in staging. Original targets were never modified."
      if [ -n "${PARSED_STAGING_DB}" ]; then
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${PARSED_STAGING_DB}' AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
        psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -c \
          "DROP DATABASE IF EXISTS \"${PARSED_STAGING_DB}\";" >/dev/null 2>&1 || true
      fi
      ;;

    *)
      echo "❌ Unknown state '${PARSED_STATE}' in state file." >&2
      rb_error=1
      ;;
  esac

  # Drop staging storage if it still exists
  if [ -n "${PARSED_STAGING_STORAGE}" ] && [ "${PARSED_STAGING_STORAGE}" != "NONE" ] && [ -d "${PARSED_STAGING_STORAGE}" ]; then
    if [ "${rb_error}" -eq 0 ]; then
      rm -rf "${PARSED_STAGING_STORAGE}"
    else
      echo "⚠️ WARNING: Staging storage preserved at '${PARSED_STAGING_STORAGE}' because rollback encountered errors." >&2
    fi
  fi

  if [ "${rb_error}" -eq 1 ]; then
    echo "❌ CRITICAL ERROR: Rollback encountered one or more errors. State file preserved at '${state_file}'." >&2
    cleanup_rb_lock
    trap - EXIT INT TERM
    return 1
  fi

  # Final verification of target resources
  if [ "${PARSED_TARGET_DB_EXISTS}" = "1" ]; then
    local final_target_oid
    final_target_oid="$(psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d postgres -t -A -c \
      "SELECT oid FROM pg_database WHERE datname='${PARSED_TARGET_DB}';" 2>/dev/null || echo "")"
    if [ -z "${final_target_oid}" ]; then
      echo "❌ CRITICAL SAFETY ERROR: Target database '${PARSED_TARGET_DB}' could not be verified after rollback!" >&2
      cleanup_rb_lock
      trap - EXIT INT TERM
      return 1
    fi
    if [ -n "${PARSED_ROLLBACK_DB_OID}" ] && [ "${PARSED_ROLLBACK_DB_OID}" != "NONE" ] && [ "${final_target_oid}" != "${PARSED_ROLLBACK_DB_OID}" ]; then
      echo "❌ CRITICAL SAFETY ERROR: Target database '${PARSED_TARGET_DB}' OID (${final_target_oid}) does not match expected pre-restore OID (${PARSED_ROLLBACK_DB_OID}) after rollback!" >&2
      cleanup_rb_lock
      trap - EXIT INT TERM
      return 1
    fi
  fi
  if [ "${PARSED_TARGET_STORAGE_EXISTS}" = "1" ] && [ -n "${PARSED_TARGET_STORAGE}" ] && [ "${PARSED_TARGET_STORAGE}" != "NONE" ]; then
    if [ ! -d "${PARSED_TARGET_STORAGE}" ]; then
      echo "❌ CRITICAL SAFETY ERROR: Target storage directory '${PARSED_TARGET_STORAGE}' could not be verified after rollback!" >&2
      cleanup_rb_lock
      trap - EXIT INT TERM
      return 1
    fi
  fi

  rm -f "${state_file}"
  rm -f "${state_file}.tmp."* 2>/dev/null || true

  cleanup_rb_lock
  trap - EXIT INT TERM

  echo "✅ Rollback and cleanup completed successfully for state file: ${state_file}"
  return 0
}

# ------------------------------------------------------------------------------
# 9. Action: Self-Verification Suite (Disposable Test Environment)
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

  # If live storage directory exists, copy its blob files into test_storage so Active Storage records match on disk
  if [ -d "${STORAGE_DIR}" ]; then
    cp -al "${STORAGE_DIR}/." "${test_storage}/" 2>/dev/null || cp -R "${STORAGE_DIR}/." "${test_storage}/"
  fi

  # Create mock Active Storage blob attachment
  echo "carty-product-image-test-bytes-$(date +%s)" > "${test_storage}/test_tenant/variants/sample_image.png"
  local original_storage_checksum
  original_storage_checksum="$(sha256sum "${test_storage}/test_tenant/variants/sample_image.png" | awk '{print $1}')"

  local test_db_dump="${test_backup_dir}/carty_backup_${verify_ts}.sql.gz"
  local test_db_enc="${test_db_dump}.enc"
  local test_storage_dump="${test_backup_dir}/carty_storage_${verify_ts}.tar.gz"
  local test_storage_enc="${test_storage_dump}.enc"
  local test_manifest_json="${test_backup_dir}/carty_manifest_${verify_ts}.json"
  local test_manifest_enc="${test_manifest_json}.enc"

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
  for _ in $(seq 1 40); do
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
  tar -czf "${test_storage_dump}" -C "${test_storage}" .
  ruby "${CRYPTO_SCRIPT}" encrypt "${test_storage_dump}" "${test_storage_enc}"

  # Generate and encrypt manifest
  ruby "${MANIFEST_SCRIPT}" generate "${test_manifest_json}" "${test_db_dump}" "${test_db_enc}" "${test_storage_dump}" "${test_storage_enc}"
  ruby "${CRYPTO_SCRIPT}" encrypt "${test_manifest_json}" "${test_manifest_enc}"
  rm -f "${test_db_dump}" "${test_storage_dump}" "${test_manifest_json}"

  if [ -f "${test_db_enc}" ] && [ -f "${test_storage_enc}" ] && [ -f "${test_manifest_enc}" ]; then
    echo "    ✅ Test 1B PASSED: Live snapshot dumped, encrypted archives and manifest created."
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
     run_restore "${test_db_enc}" "${test_storage_enc}" "${test_manifest_enc}" 2>/dev/null; then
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

  # 2B: Positive test - authorized restore succeeds with manifest
  TARGET_DB="${TEST_RESTORE_DB}" TARGET_STORAGE_DIR="${test_restore_storage}" CONFIRM_DESTRUCTIVE_RESTORE="yes" \
    run_restore "${test_db_enc}" "${test_storage_enc}" "${test_manifest_enc}"

  local restored_checksum
  restored_checksum="$(sha256sum "${test_restore_storage}/test_tenant/variants/sample_image.png" | awk '{print $1}')"

  if [ "${original_storage_checksum}" = "${restored_checksum}" ]; then
    echo "    ✅ Test 2B PASSED: Authorized restore succeeded with manifest; Active Storage checksum matched."
  else
    echo "    ❌ Test 2B FAILED: Restored file checksum mismatch!"
    exit 1
  fi

  # Test 3: Tampered Archive Rejection
  echo "--> [Test 3] Testing tampered archive rejection (AES-256-GCM authentication tag)..."
  local tampered_enc="${test_backup_dir}/tampered_${verify_ts}.sql.gz.enc"
  cp "${test_db_enc}" "${tampered_enc}"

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

  # Test 4: Manifest Swapped / Substituted Archive Rejection
  echo "--> [Test 4] Testing swapped archive detection via manifest..."
  # Try restoring using storage archive in place of db archive
  if TARGET_DB="${TEST_RESTORE_DB}" TARGET_STORAGE_DIR="${test_restore_storage}" CONFIRM_DESTRUCTIVE_RESTORE="yes" \
     run_restore "${test_storage_enc}" "${test_storage_enc}" "${test_manifest_enc}" 2>/dev/null; then
    echo "    ❌ Test 4 FAILED: Substituted archive was accepted by manifest gate!"
    exit 1
  else
    echo "    ✅ Test 4 PASSED: Swapped/mismatched archive strictly rejected by manifest gate."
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
# 9. Main Dispatcher
# ------------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  ACTION="${1:-backup}"

  case "${ACTION}" in
    backup)
      run_backup
      ;;
    restore)
      if [ $# -lt 2 ]; then
        echo "Usage: TARGET_DB=<db_name> [CONFIRM_DESTRUCTIVE_RESTORE=yes] $0 restore <db_encrypted_archive.sql.gz.enc> [storage_encrypted_archive.tar.gz.enc] [manifest_archive.json.enc]"
        exit 1
      fi
      run_restore "$2" "${3:-}" "${4:-}"
      ;;
    rollback-cutover)
      shift
      run_rollback_cutover "$@"
      ;;
    status-cutover)
      shift
      run_status_cutover "$@"
      ;;
    download)
      run_download "${2:-latest}" "${3:-${BACKUP_DIR}}"
      ;;
    restore_remote)
      run_restore_remote "${2:-latest}"
      ;;
    cleanup_multiparts)
      run_cleanup_multiparts "${2:-86400}"
      ;;
    verify)
      run_verification
      ;;
    *)
      echo "Usage: $0 [backup | restore <db_enc> [storage_enc] [manifest_enc] | rollback-cutover [options] [target_db|state_file] | status-cutover [target_db|state_file] | download <ts|latest> [dest] | restore_remote <ts|latest> | cleanup_multiparts [seconds] | verify]"
      exit 1
      ;;
  esac
fi
