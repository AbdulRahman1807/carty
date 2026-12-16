# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "timeout"

class BackupAndRecoveryTest < ActiveSupport::TestCase
  SCRIPT_DIR = Rails.root.join("script")
  CRYPTO_SCRIPT = SCRIPT_DIR.join("backup_crypto.rb").to_s
  BACKUP_SCRIPT = SCRIPT_DIR.join("db_backup_restore.sh").to_s

  DR_CONCURRENCY_LOCK = "/tmp/carty_dr_test_isolation.lock"

  # What the scripts read to find the database and their working directory. Each test sets them
  # (see isolate_script_environment) and teardown puts the originals back.
  SCRIPT_ENV_KEYS = %w[POSTGRES_USER POSTGRES_PASSWORD POSTGRES_DB DB_NAME DB_HOST DB_PORT DATABASE_URL BACKUP_DIR].freeze

  def setup
    @tmpdir = Dir.mktmpdir("carty_backup_test_")
    isolate_script_environment
    @dr_lock_file = File.open(DR_CONCURRENCY_LOCK, File::RDWR | File::CREAT, 0644)
    @dr_lock_file.flock(File::LOCK_SH)
  end

  def teardown
    @saved_script_env&.each { |key, value| ENV[key] = value }
    drop_test_databases
    if @dr_lock_file
      @dr_lock_file.flock(File::LOCK_UN) rescue nil
      @dr_lock_file.close rescue nil
    end
    FileUtils.rm_rf(@tmpdir)
  end

  # Every script run inherits these unless the test passes its own: the test database, as the
  # test's database user, and lock, state and temporary restore files kept in @tmpdir. Without
  # them a script reads the container's own settings, which in the dev container name the
  # development database and another user, and writes its files into the repo's backups/.
  def isolate_script_environment
    db = active_test_db_config
    @saved_script_env = SCRIPT_ENV_KEYS.index_with { |key| ENV[key] }
    {
      "POSTGRES_USER" => db[:user], "POSTGRES_PASSWORD" => db[:password],
      "POSTGRES_DB" => db[:database], "DB_NAME" => db[:database],
      "DB_HOST" => db[:host], "DB_PORT" => db[:port], "DATABASE_URL" => "",
      "BACKUP_DIR" => File.join(@tmpdir, "backups"),
    }.each { |key, value| ENV[key] = value }
    FileUtils.mkdir_p(ENV["BACKUP_DIR"])
  end

  # A unique name for a database this test creates, directly or through the backup script.
  # teardown drops it, along with the copies the script makes of it (<name>_prerestore_...).
  def unique_database_name(prefix)
    name = "#{prefix}_#{SecureRandom.hex(4)}"
    (@test_databases ||= []) << name
    name
  end

  def drop_test_databases
    return if @test_databases.blank?

    db = active_test_db_config
    env = { "PGPASSWORD" => db[:password] }
    psql = ["psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-Atc"]
    @test_databases.each do |name|
      copies, = Open3.capture3(env, *psql, "SELECT datname FROM pg_database WHERE datname LIKE '#{name}\\_%'")
      # One statement per database: psql runs several in one transaction, where DROP DATABASE can't run.
      [name, *copies.split("\n")].each do |database|
        Open3.capture3(env, *psql, %(DROP DATABASE IF EXISTS "#{database}" WITH (FORCE)))
      end
    end
  end

  def active_test_db_config
    current_db = ActiveRecord::Base.connection.current_database
    conn_config = ActiveRecord::Base.connection_db_config.configuration_hash

    host = conn_config[:host] || ENV["DB_HOST"] || "localhost"
    port = (conn_config[:port] || ENV["DB_PORT"] || "5432").to_s
    user = conn_config[:username] || ENV["POSTGRES_USER"] || "postgres"
    pass = (conn_config[:password] || ENV["POSTGRES_PASSWORD"] || "password").to_s

    if current_db.match?(/\A(ecommerce_development|ecommerce_production|production)\z/i)
      raise "CRITICAL TEST ISOLATION ERROR: Active test connection '#{current_db}' is not an authorized test database"
    end

    {
      host: host,
      port: port,
      user: user,
      password: pass,
      database: current_db,
    }
  end

  # --- Backup Crypto Unit Tests ---

  test "backup_crypto encrypts and decrypts with AES-256-GCM successfully" do
    plain_file = File.join(@tmpdir, "sample.txt")
    enc_file = File.join(@tmpdir, "sample.txt.enc")
    dec_file = File.join(@tmpdir, "sample.decrypted.txt")

    original_content = "Carty production database snapshot payload: #{SecureRandom.hex(64)}"
    File.write(plain_file, original_content)

    test_key = SecureRandom.hex(32)

    # Encrypt
    _, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    assert status.success?, "Encryption failed: #{stderr}"
    assert File.exist?(enc_file)
    assert_equal 0600, File.stat(enc_file).mode & 0777

    # Decrypt
    _, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "decrypt", enc_file, dec_file
    )
    assert status.success?, "Decryption failed: #{stderr}"
    assert File.exist?(dec_file)
    assert_equal original_content, File.read(dec_file)
  end

  test "backup_crypto strictly rejects tampered archive with exit code 3" do
    plain_file = File.join(@tmpdir, "sample.txt")
    enc_file = File.join(@tmpdir, "sample.txt.enc")
    dec_file = File.join(@tmpdir, "sample.decrypted.txt")

    File.write(plain_file, "Sensitive order data payload")
    test_key = SecureRandom.hex(32)

    _out, _err, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    assert status.success?

    # Tamper with 1 byte in the ciphertext payload (offset 50)
    bytes = File.binread(enc_file)
    tampered_bytes = bytes.dup
    tampered_bytes.setbyte(50, tampered_bytes.getbyte(50) ^ 0xFF)
    File.binwrite(enc_file, tampered_bytes)

    # Attempt decryption
    _, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "decrypt", enc_file, dec_file
    )
    assert_not status.success?, "Tampered archive must not be accepted"
    assert_equal 3, status.exitstatus, "Tampered archive must exit with code 3"
    assert_match(/CRYPTOGRAPHIC INTEGRITY ERROR/, stderr)
    assert_not File.exist?(dec_file), "Partial plaintext must be deleted on tag verification failure"
  end

  test "backup_crypto strictly rejects wrong key with exit code 3" do
    plain_file = File.join(@tmpdir, "sample.txt")
    enc_file = File.join(@tmpdir, "sample.txt.enc")
    dec_file = File.join(@tmpdir, "sample.decrypted.txt")

    File.write(plain_file, "Customer card tokens payload")
    correct_key = SecureRandom.hex(32)
    wrong_key = SecureRandom.hex(32)

    _out, _err, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => correct_key },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    assert status.success?

    # Attempt decryption with wrong key
    _, _, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => wrong_key },
      "ruby", CRYPTO_SCRIPT, "decrypt", enc_file, dec_file
    )
    assert_not status.success?, "Decryption with wrong key must fail"
    assert_equal 3, status.exitstatus, "Wrong-key decryption must exit with code 3"
    assert_not File.exist?(dec_file)
  end

  test "backup_crypto aborts with exit code 1 when key is missing" do
    plain_file = File.join(@tmpdir, "sample.txt")
    enc_file = File.join(@tmpdir, "sample.txt.enc")
    File.write(plain_file, "Test content")

    _out, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => "", "BACKUP_ENCRYPTION_KEY_FILE" => "" },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    assert_not status.success?
    assert_equal 1, status.exitstatus
    assert_match(/BACKUP_ENCRYPTION_KEY or valid BACKUP_ENCRYPTION_KEY_FILE must be provided/, stderr)
  end

  # --- Offsite Transport Contract Tests ---

  test "backup script fails closed when BACKUP_OFFSITE_REQUIRED is true and destinations are unset" do
    env = {
      "BACKUP_OFFSITE_REQUIRED" => "true",
      "BACKUP_OFFSITE_DESTINATION" => "",
      "BACKUP_OFFSITE_COMMAND" => "",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "BACKUP_DIR" => File.join(@tmpdir, "backups"),
      "STORAGE_DIR" => File.join(@tmpdir, "storage"),
    }

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "/tmp/dummy.sql.gz.enc"
    )

    _out, stderr, status = Open3.capture3(env, "bash", "-c", cmd)
    assert_not status.success?, "Must fail when offsite replication is required but unconfigured"
    assert_match(/Offsite backup is marked as required.*neither BACKUP_OFFSITE_DESTINATION nor BACKUP_OFFSITE_COMMAND is configured/, stderr)
  end

  test "backup script offsite command hook executes and fails when command exits non-zero" do
    env = {
      "BACKUP_OFFSITE_COMMAND" => "false",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
    }

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "/tmp/dummy.sql.gz.enc"
    )

    _out, stderr, status = Open3.capture3(env, "bash", "-c", cmd)
    assert_not status.success?, "Failing offsite command hook must exit with non-zero status"
    assert_match(/BACKUP_OFFSITE_COMMAND failed/, stderr)
  end

  test "backup script offsite destination directory copies archives safely without key leakage" do
    offsite_dir = File.join(@tmpdir, "offsite_vault")
    dummy_enc = File.join(@tmpdir, "carty_backup_test.sql.gz.enc")
    File.write(dummy_enc, "mock_encrypted_payload")

    env = {
      "BACKUP_OFFSITE_DESTINATION" => offsite_dir,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
    }

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "#{dummy_enc}"
    )

    _, _err, status = Open3.capture3(env, "bash", "-c", cmd)
    assert status.success?
    assert File.exist?(File.join(offsite_dir, "carty_backup_test.sql.gz.enc"))
    assert_not File.exist?(File.join(offsite_dir, ".backup_key")), "Encryption keys must never be in offsite storage"
  end

  test "a lock held by a process that cannot be signalled is not taken over" do
    backup_dir = File.join(@tmpdir, "foreign_lock_vault")
    FileUtils.mkdir_p(backup_dir)

    # Without flock the script locks with a directory. `kill -0` fails for another user's process.
    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      command() { if [ "$2" = "flock" ]; then return 1; fi; builtin command "$@"; }
      kill() { return 1; }
      mkdir -p "${BACKUP_DIR}/.restore_cutover_carty.lock_d"
      echo "$$" > "${BACKUP_DIR}/.restore_cutover_carty.lock_d/pid"
      acquire_cutover_lock carty
    )

    _out, err, status = Open3.capture3({ "BACKUP_DIR" => backup_dir }, "bash", "-c", cmd)
    assert_not status.success?
    assert_no_match(/Stale restore lock/, err)
    assert_match(/currently active for target 'carty'/, err)
  end

  # --- Restore Safety & Destructive Safeguard Tests ---

  test "restore command rejects execution when TARGET_DB is omitted and does not default to live db" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "", # omitted
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    assert_not status.success?, "Restore without TARGET_DB must fail"
    assert_match(/TARGET_DB must be explicitly specified/, stderr)
  end

  test "restore command rejects restoring into live database without ALLOW_PRODUCTION_OVERWRITE=yes" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "POSTGRES_DB" => "ecommerce_production",
      "TARGET_DB" => "ecommerce_production",
      "ALLOW_PRODUCTION_OVERWRITE" => "no",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    assert_not status.success?, "Live database overwrite without explicit flag must fail"
    assert_match(/CRITICAL SAFETY GUARD.*matches the configured live database/, stderr)
  end

  test "restore command rejects invalid database names or PostgreSQL system catalogs" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    # SQL injection attempt / invalid characters
    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "drop_db;--malicious",
    }
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    assert_not status.success?
    assert_match(/Invalid target database name/, stderr)

    # System catalog protection
    env["TARGET_DB"] = "postgres"
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    assert_not status.success?
    assert_match(/Refusing to restore into PostgreSQL system database/, stderr)
  end

  test "restore command requires CONFIRM_DESTRUCTIVE_RESTORE=yes when target storage already has files" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    dummy_storage_enc = File.join(@tmpdir, "dummy_storage.tar.gz.enc")
    File.write(dummy_enc, "mock_payload")
    File.write(dummy_storage_enc, "mock_storage_payload")

    existing_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(existing_storage)
    File.write(File.join(existing_storage, "existing_product_img.png"), "existing_bytes")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "disposable_restore_test_db",
      "TARGET_STORAGE_DIR" => existing_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "no",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc, dummy_storage_enc)
    assert_not status.success?, "Restoring into non-empty storage without confirmation must fail"
    assert_match(/Target storage directory.*already contains files.*CONFIRM_DESTRUCTIVE_RESTORE=yes/m, stderr)
    assert File.exist?(File.join(existing_storage, "existing_product_img.png")), "Existing storage files must remain untouched"
  end

  # --- Point-in-Time Consistency Strategy Tests ---

  test "PostgreSQL snapshot lifetime: pg_dump strictly rejects snapshot if exporting transaction commits before import" do
    db = active_test_db_config

    out, err, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database], "-t", "-A",
      "-c", "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ; SELECT pg_export_snapshot(); COMMIT;"
    )
    assert status.success?, "Failed to export snapshot from #{db[:database]}: #{err}"
    snapshot_id = out.lines.map(&:strip).find { |l| l =~ /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{8}-[0-9]+/ }
    assert snapshot_id.present?, "Expected valid snapshot ID string, got: #{out}"

    # Attempt to use the snapshot after its exporting transaction has committed
    _dump_out, dump_err, dump_status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "--snapshot=#{snapshot_id}", "--schema-only", "-f", "/dev/null"
    )
    assert_not dump_status.success?, "pg_dump must fail when given an expired/committed snapshot"
    assert_equal 1, dump_status.exitstatus
    assert_match(/invalid snapshot identifier/, dump_err)
  end

  test "PostgreSQL snapshot lifetime: pg_dump succeeds when exporting transaction is kept alive" do
    db = active_test_db_config
    dump_output = File.join(@tmpdir, "alive_snapshot.sql")

    Open3.popen3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database], "-t", "-A"
    ) do |sin, sout, serr, wait_thr|
      begin
        sin.puts "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;"
        sin.puts "SELECT pg_export_snapshot();"
        sin.flush

        snap_id = ""
        while (line = sout.gets)
          trimmed = line.strip
          if trimmed =~ /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{8}-[0-9]+/
            snap_id = trimmed
            break
          end
        end
        err_msg = serr.read_nonblock(4096) rescue ""
        assert snap_id.present?, "Snapshot ID should be returned from active transaction. Error: #{err_msg}"

        # While the exporting transaction is still active, pg_dump should successfully import the snapshot
        _out, err, status = Open3.capture3(
          { "PGPASSWORD" => db[:password] },
          "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
          "--snapshot=#{snap_id}", "--schema-only", "-f", dump_output
        )
        assert status.success?, "pg_dump must succeed while exporter transaction is alive: #{err}"
        assert File.exist?(dump_output)
      ensure
        sin.puts "COMMIT;" rescue nil
        sin.close rescue nil
        wait_thr.join(5)
      end
    end
  end

  test "restore verifies database connection identity and rejects invalid credentials before mutations" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    db_host = ENV.fetch("DB_HOST", "db")
    db_port = ENV.fetch("DB_PORT", "5432")

    env = {
      "DATABASE_URL" => "postgres://postgres:incorrect_password_that_fails_auth@#{db_host}:#{db_port}/some_target_db",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "some_target_db",
      "POSTGRES_PASSWORD" => "incorrect_password_that_fails_auth",
      "PGPASSWORD" => "incorrect_password_that_fails_auth",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    assert_not status.success?, "Restore must abort when PostgreSQL authentication fails"
    assert_match(/Failed to authenticate to PostgreSQL server/, stderr)
  end

  test "disposable database negative test: unconfirmed restore preserves sentinel records" do
    db = active_test_db_config
    sentinel_db = unique_database_name("ecommerce_sentinel_negative_test")

    # 1. Provision disposable database with a sentinel record
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{sentinel_db};")
    begin
      Open3.capture3(
        { "PGPASSWORD" => db[:password] },
        "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", sentinel_db,
        "-c", "CREATE TABLE sentinel_vault (id serial primary key, secret_token text); INSERT INTO sentinel_vault (secret_token) VALUES ('SENTINEL_IMMUTABLE_CANARY');"
      )

      dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
      File.write(dummy_enc, "mock_encrypted_payload")

      # Case A: Restore without CONFIRM_DESTRUCTIVE_RESTORE
      env_a = {
        "DB_HOST" => db[:host],
        "DB_PORT" => db[:port],
        "POSTGRES_USER" => db[:user],
        "POSTGRES_PASSWORD" => db[:password],
        "PGPASSWORD" => db[:password],
        "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
        "TARGET_DB" => sentinel_db,
        "CONFIRM_DESTRUCTIVE_RESTORE" => "no",
      }
      _out_a, err_a, status_a = Open3.capture3(env_a, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
      assert_not status_a.success?, "Restore without confirmation must fail"
      assert_match(/already exists.*CONFIRM_DESTRUCTIVE_RESTORE=yes/m, err_a)

      # Verify sentinel record remains untouched
      check_a, _e, _s = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", sentinel_db, "-t", "-A", "-c", "SELECT secret_token FROM sentinel_vault;")
      assert_equal "SENTINEL_IMMUTABLE_CANARY", check_a.strip, "Sentinel record must not be touched"

      # Case B: Restore with ALLOW_PRODUCTION_OVERWRITE=yes but without CONFIRM_DESTRUCTIVE_RESTORE=yes
      env_b = {
        "DB_HOST" => db[:host],
        "DB_PORT" => db[:port],
        "POSTGRES_USER" => db[:user],
        "POSTGRES_PASSWORD" => db[:password],
        "PGPASSWORD" => db[:password],
        "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
        "TARGET_DB" => sentinel_db,
        "ALLOW_PRODUCTION_OVERWRITE" => "yes",
        "CONFIRM_DESTRUCTIVE_RESTORE" => "no",
      }
      _out_b, err_b, status_b = Open3.capture3(env_b, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
      assert_not status_b.success?, "ALLOW_PRODUCTION_OVERWRITE must not bypass existing database check"
      assert_match(/already exists.*CONFIRM_DESTRUCTIVE_RESTORE=yes/m, err_b)

      check_b, _e, _s = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", sentinel_db, "-t", "-A", "-c", "SELECT secret_token FROM sentinel_vault;")
      assert_equal "SENTINEL_IMMUTABLE_CANARY", check_b.strip, "Sentinel record must remain intact"
    end
  end

  test "hardlink storage snapshotting preserves files across concurrent deletion" do
    live_storage = File.join(@tmpdir, "live_storage")
    snapshot_dir = File.join(@tmpdir, "snapshot_dir")
    FileUtils.mkdir_p(File.join(live_storage, "product_images"))

    sample_file = File.join(live_storage, "product_images", "active_hero.png")
    File.write(sample_file, "authoritative_image_data_#{SecureRandom.hex(32)}")
    sample_checksum = Digest::SHA256.file(sample_file).hexdigest

    # 1. Take hardlink snapshot (cp -al)
    FileUtils.mkdir_p(snapshot_dir)
    system("cp", "-al", "#{live_storage}/.", "#{snapshot_dir}/")

    # 2. Simulate concurrent deletion in live storage while backup is running
    File.delete(sample_file)
    assert_not File.exist?(sample_file), "Live file was deleted concurrently"

    # 3. Verify snapshot retained the file with identical checksum
    snapshotted_file = File.join(snapshot_dir, "product_images", "active_hero.png")
    assert File.exist?(snapshotted_file), "Snapshotted file must survive concurrent deletion in live storage"
    assert_equal sample_checksum, Digest::SHA256.file(snapshotted_file).hexdigest
  end

  test "in-place write alters hardlinked inode demonstrating why application quiescence is necessary for in-flight writes" do
    live_storage = File.join(@tmpdir, "live_storage")
    snapshot_dir = File.join(@tmpdir, "snapshot_dir")
    FileUtils.mkdir_p(File.join(live_storage, "product_images"))

    sample_file = File.join(live_storage, "product_images", "in_flight_blob.png")
    File.write(sample_file, "initial_chunk_data")

    # Hardlink snapshot
    FileUtils.mkdir_p(snapshot_dir)
    system("cp", "-al", "#{live_storage}/.", "#{snapshot_dir}/")

    snapshotted_file = File.join(snapshot_dir, "product_images", "in_flight_blob.png")
    assert File.exist?(snapshotted_file)

    # Simulate in-place append or write to live file (such as an in-flight upload stream)
    File.open(sample_file, "a") { |f| f.write("_appended_bytes") }

    # Because both point to the same inode, the hardlink snapshot also observes the mutation
    assert_equal "initial_chunk_data_appended_bytes", File.read(snapshotted_file),
                 "Demonstrates that hardlinks share inodes; in-flight writes alter snapshot data, necessitating application-level quiescence for strict point-in-time consistency"
  end

  test "recursive copy fallback creates independent copies but is non-atomic under concurrent mutation" do
    live_storage = File.join(@tmpdir, "live_storage_fallback")
    snapshot_dir = File.join(@tmpdir, "snapshot_fallback")
    FileUtils.mkdir_p(File.join(live_storage, "blobs"))

    sample_file = File.join(live_storage, "blobs", "completed_blob.png")
    File.write(sample_file, "authoritative_blob_bytes")

    # Recursive copy fallback (cp -r)
    FileUtils.mkdir_p(snapshot_dir)
    system("cp", "-r", "#{live_storage}/.", "#{snapshot_dir}/")

    snapshotted_file = File.join(snapshot_dir, "blobs", "completed_blob.png")
    assert File.exist?(snapshotted_file)

    # In contrast to hardlinks, recursive copy duplicates data blocks (different inodes)
    assert_not_equal File.stat(sample_file).ino, File.stat(snapshotted_file).ino,
                     "Recursive copy allocates new inodes"

    # Subsequent in-place modifications to the live file do NOT alter the recursive copy
    File.open(sample_file, "a") { |f| f.write("_modified_after_copy") }
    assert_equal "authoritative_blob_bytes", File.read(snapshotted_file),
                 "Recursive copy is isolated from post-copy live mutations, but is non-atomic across multiple files"
  end

  # --- Shutdown Quiescence & In-Flight Work Lifecycle Tests ---

  class ::HeldDisposableCleanJob < ApplicationJob
    self.queue_adapter = :solid_queue
    queue_as :default

    def perform(pass, host, port, user, name, tbl, s_file)
      sleep 0.25 # Hold job open in worker thread
      Open3.capture3({ "PGPASSWORD" => pass }, "psql", "-h", host, "-p", port, "-U", user, "-d", name, "-c", "INSERT INTO #{tbl} (val) VALUES ('SOLID_QUEUE_JOB_SUCCESS');")
      File.write(s_file, "SOLID_QUEUE_STORAGE_SUCCESS")
    end
  end

  class ::HeldDisposableTimeoutJob < ApplicationJob
    self.queue_adapter = :solid_queue
    queue_as :default

    def perform(pass, host, port, user, name, tbl)
      sleep 2.0 # Deliberately longer than worker shutdown timeout
      Open3.capture3({ "PGPASSWORD" => pass }, "psql", "-h", host, "-p", port, "-U", user, "-d", name, "-c", "INSERT INTO #{tbl} (val) VALUES ('NEVER_REACHED');")
    end
  end

  test "Puma lifecycle shutdown: in-flight HTTP request writing to DB and storage completes before server terminates" do
    require "puma"
    require "net/http"

    db = active_test_db_config
    table_name = "test_puma_shutdown_#{SecureRandom.hex(4)}"
    storage_file = File.join(@tmpdir, "puma_storage_file.bin")

    # 1. Prepare disposable database table in test database
    _, err, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "CREATE TABLE #{table_name} (id serial, val text);"
    )
    assert status.success?, "Failed to create table in #{db[:database]}: #{err}"

    # Pick an ephemeral port
    server_socket = TCPServer.new("127.0.0.1", 0)
    port = server_socket.addr[1]
    server_socket.close

    request_started = Thread::Queue.new
    allow_finish = Thread::Queue.new

    app = ->(_env) {
      request_started.push(true)
      allow_finish.pop # Wait until shutdown drain is initiated
      Open3.capture3(
        { "PGPASSWORD" => db[:password] },
        "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
        "-c", "INSERT INTO #{table_name} (val) VALUES ('PUMA_HTTP_WRITE_SUCCESS');"
      )
      File.write(storage_file, "PUMA_STORAGE_WRITE_SUCCESS")
      [200, { "content-type" => "text/plain" }, ["OK"]]
    }

    server = Puma::Server.new(app)
    server.add_tcp_listener "127.0.0.1", port
    server_thread = server.run

    # Wait until Puma is actively accepting connections
    ready = false
    50.times do
      begin
        s = TCPSocket.new("127.0.0.1", port)
        s.close
        ready = true
        break
      rescue Errno::ECONNREFUSED
        sleep 0.02
      end
    end
    assert ready, "Puma server must be listening before client connects"

    client_res = nil
    client_thread = Thread.new do
      client_res = Net::HTTP.get_response(URI("http://127.0.0.1:#{port}/"))
    end

    # Confirm the request has arrived and entered its processing path before shutdown starts
    Timeout.timeout(5) do
      request_started.pop
    end

    # Initiate graceful stop while request is in flight
    allow_finish.push(true)
    server.stop(true) # Synchronously drains thread pool
    client_thread.join(5)

    assert_not server_thread.alive?, "Puma server thread must terminate after draining"
    assert_not_nil client_res, "Client must receive response"
    assert_equal "200", client_res.code, "In-flight HTTP request must complete with HTTP 200"

    out, _, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-t", "-A", "-c", "SELECT val FROM #{table_name};"
    )
    assert status.success?
    assert_equal "PUMA_HTTP_WRITE_SUCCESS", out.strip, "Puma must allow in-flight request to commit DB write"
    assert File.exist?(storage_file), "Puma must allow in-flight request to complete storage file write"
    assert_equal "PUMA_STORAGE_WRITE_SUCCESS", File.read(storage_file)
  ensure
    allow_finish&.push(true) rescue nil
    server&.halt(true) if server_thread&.alive?
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "DROP TABLE IF EXISTS #{table_name};"
    ) if db
  end

  test "Solid Queue lifecycle shutdown: in-flight job completes and commits DB and storage writes before worker terminates" do
    require "solid_queue"

    db = active_test_db_config
    table_name = "test_sq_clean_#{SecureRandom.hex(4)}"
    storage_file = File.join(@tmpdir, "sq_storage_file.bin")

    _, err, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "CREATE TABLE #{table_name} (id serial, val text);"
    )
    assert status.success?, "Failed to create table in #{db[:database]}: #{err}"

    SolidQueue::Job.destroy_all
    HeldDisposableCleanJob.perform_later(db[:password], db[:host], db[:port], db[:user], db[:database], table_name, storage_file)

    worker = SolidQueue::Worker.new(queues: "*", threads: 1, polling_interval: 0.05)
    worker_thread = Thread.new { worker.start }

    # Allow worker to claim and start executing the job
    Timeout.timeout(5) do
      sleep 0.02 until SolidQueue::ClaimedExecution.any?
    end
    # Initiate graceful stop while job is running
    worker.stop
    worker_thread.join(5)

    assert_not worker_thread.alive?, "Worker thread must terminate after draining"
    out, _, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-t", "-A", "-c", "SELECT val FROM #{table_name};"
    )
    assert status.success?
    assert_equal "SOLID_QUEUE_JOB_SUCCESS", out.strip, "Solid Queue worker must drain and commit active job within grace period"
    assert File.exist?(storage_file)
    assert_equal "SOLID_QUEUE_STORAGE_SUCCESS", File.read(storage_file)
  ensure
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "DROP TABLE IF EXISTS #{table_name};"
    ) if db
  end

  test "Solid Queue lifecycle shutdown: in-flight job exceeding shutdown timeout is aborted rather than completed" do
    require "solid_queue"

    db = active_test_db_config
    table_name = "test_sq_timeout_#{SecureRandom.hex(4)}"

    _, err, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "CREATE TABLE #{table_name} (id serial, val text);"
    )
    assert status.success?, "Failed to create table in #{db[:database]}: #{err}"

    SolidQueue::Job.destroy_all
    HeldDisposableTimeoutJob.perform_later(db[:password], db[:host], db[:port], db[:user], db[:database], table_name)

    orig_timeout = SolidQueue.shutdown_timeout
    SolidQueue.shutdown_timeout = 0.15

    worker = SolidQueue::Worker.new(queues: "*", threads: 1, polling_interval: 0.05)
    worker_thread = Thread.new { worker.start }

    Timeout.timeout(5) do
      sleep 0.02 until SolidQueue::ClaimedExecution.any?
    end
    # Trigger stop while 2.0s job is running with a 0.15s timeout
    worker.stop
    worker_thread.join(2)

    assert_not worker_thread.alive?, "Worker thread must terminate when shutdown timeout expires"
    out, _, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-t", "-A", "-c", "SELECT count(*) FROM #{table_name};"
    )
    assert status.success?
    assert_equal "0", out.strip, "Jobs exceeding shutdown timeout must not be allowed to finish or commit"
  ensure
    SolidQueue.shutdown_timeout = orig_timeout if orig_timeout
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "DROP TABLE IF EXISTS #{table_name};"
    ) if db
  end

  test "forced shutdown divergence: PostgreSQL rollback aborts uncommitted DB record but leaves orphaned filesystem writes" do
    db = active_test_db_config
    table_name = "test_divergence_#{SecureRandom.hex(4)}"
    orphaned_upload_file = File.join(@tmpdir, "in_flight_upload.bin")

    _, err, status = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
      "-c", "CREATE TABLE #{table_name} (id serial, val text);"
    )
    assert status.success?, "Failed to create table in #{db[:database]}: #{err}"

    begin
      # Launch child simulating in-flight file upload with database transaction
      pipe_in, pipe_out = IO.pipe
      pid = fork do
        pipe_in.close
        # 1. Simulates writing data blocks directly to storage
        File.write(orphaned_upload_file, "PARTIAL_UPLOAD_DATA_BLOCKS")

        # 2. Simulates open uncommitted database transaction
        Open3.popen2(
          { "PGPASSWORD" => db[:password] },
          "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database]
        ) do |sin, _sout, _wait_thr|
          sin.puts "BEGIN;"
          sin.puts "INSERT INTO #{table_name} (val) VALUES ('UNCOMMITTED_ATTACHMENT_METADATA');"
          sin.flush
          pipe_out.puts "UNCOMMITTED_DATA_INSERTED"
          pipe_out.flush
          sleep 10
        end
        exit 0
      end

      pipe_out.close
      assert_equal "UNCOMMITTED_DATA_INSERTED", pipe_in.gets.strip

      # 3. Simulate Docker sending SIGKILL when timeout expires
      Process.kill("KILL", pid)
      Process.wait(pid)

      # 4. PostgreSQL automatically rolls back the uncommitted transaction
      out = nil
      status = nil
      50.times do
        out, _err, status = Open3.capture3(
          { "PGPASSWORD" => db[:password] },
          "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
          "-t", "-A", "-c", "SELECT count(*) FROM #{table_name};"
        )
        break if status.success? && out.strip == "0"
        sleep 0.05
      end
      assert status.success?, "psql failed query on #{db[:database]}"
      assert_equal "0", out.strip, "PostgreSQL automatically rolls back uncommitted transaction on forced termination"

      # 5. BUT the filesystem file remains on disk! PostgreSQL rollback cannot roll back filesystem writes
      assert File.exist?(orphaned_upload_file), "Filesystem writes remain on disk even when PostgreSQL rolls back"
      assert_equal "PARTIAL_UPLOAD_DATA_BLOCKS", File.read(orphaned_upload_file)
    ensure
      Open3.capture3(
        { "PGPASSWORD" => db[:password] },
        "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", db[:database],
        "-c", "DROP TABLE IF EXISTS #{table_name};"
      ) if db
    end
  end

  # --- Phase 5: Failure, Secret Redaction, and Retrieval Security Tests ---

  test "restore command fails safely when database or storage archive is missing" do
    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "disposable_db",
    }

    # Missing database archive
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", "/nonexistent/archive.sql.gz.enc")
    assert_not status.success?, "Restore must fail when database archive does not exist"
    assert_match(/Database encrypted archive not found/, stderr)

    # Missing storage archive
    dummy_db_enc = File.join(@tmpdir, "valid_db.sql.gz.enc")
    File.write(dummy_db_enc, "mock_data")
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_db_enc, "/nonexistent/storage.tar.gz.enc")
    assert_not status.success?, "Restore must fail when specified storage archive does not exist"
    assert_match(/Storage encrypted archive not found/, stderr)
  end

  test "backup and restore logs do not expose secrets or encryption keys" do
    secret_key = "sensitive_secret_key_#{SecureRandom.hex(16)}"
    db_pass = ENV.fetch("POSTGRES_PASSWORD", "password")

    env = {
      "BACKUP_ENCRYPTION_KEY" => secret_key,
      "TARGET_DB" => "disposable_redaction_db",
    }

    dummy_enc = File.join(@tmpdir, "sample.sql.gz.enc")
    File.write(dummy_enc, "mock_data")

    stdout, stderr, _status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    combined_log = "#{stdout}\n#{stderr}"

    assert_not_includes combined_log, secret_key, "Logs must never print BACKUP_ENCRYPTION_KEY"
    assert_not_includes combined_log, "PGPASSWORD=#{db_pass}", "Logs must never print raw PGPASSWORD assignment"
  end

  test "disposable end-to-end backup and restore verifies sentinel record and storage checksum" do
    db = active_test_db_config

    source_db = unique_database_name("ecommerce_src_e2e")
    target_db = unique_database_name("ecommerce_dst_e2e")
    test_key = SecureRandom.hex(32)

    src_storage = File.join(@tmpdir, "src_storage")
    dst_storage = File.join(@tmpdir, "dst_storage")
    backup_vault = File.join(@tmpdir, "isolated_vault")
    FileUtils.mkdir_p(src_storage)
    FileUtils.mkdir_p(dst_storage)
    FileUtils.mkdir_p(backup_vault)

    # 1. Provision source database with sentinel table and row
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{source_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", source_db, "-c", "CREATE TABLE sentinel_proof (id serial primary key, token text); INSERT INTO sentinel_proof (token) VALUES ('CANARY_OPS06_VALIDATED');")

    # 2. Provision source storage file and record SHA-256
    sentinel_file = File.join(src_storage, "product_hero_blob.png")
    File.write(sentinel_file, "BINARY_CANARY_IMAGE_PAYLOAD_#{SecureRandom.hex(32)}")
    expected_checksum = Digest::SHA256.file(sentinel_file).hexdigest

    begin
      # 3. Execute backup against disposable source
      env_backup = {
        "DB_HOST" => db[:host],
        "DB_PORT" => db[:port],
        "DB_USER" => db[:user],
        "DB_PASSWORD" => db[:password],
        "POSTGRES_DB" => source_db,
        "DATABASE_URL" => "postgresql://#{db[:user]}:#{db[:password]}@#{db[:host]}:#{db[:port]}/#{source_db}",
        "STORAGE_DIR" => src_storage,
        "BACKUP_DIR" => backup_vault,
        "BACKUP_ENCRYPTION_KEY" => test_key,
        "BACKUP_OFFSITE_REQUIRED" => "false",
      }
      out_b, err_b, status_b = Open3.capture3(env_backup, "bash", BACKUP_SCRIPT, "backup")
      assert status_b.success?, "Backup failed: #{err_b}\n#{out_b}"

      db_archives = Dir.glob(File.join(backup_vault, "carty_backup_*.sql.gz.enc"))
      storage_archives = Dir.glob(File.join(backup_vault, "carty_storage_*.tar.gz.enc"))
      manifest_archives = Dir.glob(File.join(backup_vault, "carty_manifest_*.json.enc"))
      assert_equal 1, db_archives.size
      assert_equal 1, storage_archives.size
      assert_equal 1, manifest_archives.size
      db_enc_file = db_archives.first
      storage_enc_file = storage_archives.first
      manifest_enc_file = manifest_archives.first

      # 4. Mutate source to prove restore restores the snapshot, not live state
      Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", source_db, "-c", "UPDATE sentinel_proof SET token = 'MUTATED_AFTER_BACKUP';")
      File.write(sentinel_file, "CORRUPTED_AFTER_BACKUP")

      # 5. Restore into target database and target storage directory
      env_restore = {
        "DB_HOST" => db[:host],
        "DB_PORT" => db[:port],
        "DB_USER" => db[:user],
        "DB_PASSWORD" => db[:password],
        "DATABASE_URL" => "",
        "BACKUP_ENCRYPTION_KEY" => test_key,
        "TARGET_DB" => target_db,
        "TARGET_STORAGE_DIR" => dst_storage,
        "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      }
      out_r, err_r, status_r = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_file, storage_enc_file, manifest_enc_file)
      assert status_r.success?, "Restore failed: #{err_r}\n#{out_r}"

      # 6. Verify target database sentinel integrity
      out_q, _, status_q = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT token FROM sentinel_proof;")
      assert status_q.success?
      assert_equal "CANARY_OPS06_VALIDATED", out_q.strip, "Restored database must contain original pre-mutation sentinel"

      # 7. Verify restored storage file integrity and checksum
      restored_file = File.join(dst_storage, "product_hero_blob.png")
      assert File.exist?(restored_file), "Restored storage file must exist"
      assert_equal expected_checksum, Digest::SHA256.file(restored_file).hexdigest, "Restored file checksum must match original"
    end
  end

  # In production the backups volume and the storage volume are separate mounts, and a hardlink
  # can't cross mounts. BACKUP_DIR here is on /dev/shm (tmpfs), so it is a different filesystem
  # from STORAGE_DIR, as in production. A stand-in tar records the link count of every file it
  # archives: 2 means the snapshot hardlinked the upload instead of copying it.
  test "the storage snapshot hardlinks uploads even when backups are on another filesystem, and leaves nothing behind" do
    skip "needs /dev/shm on its own filesystem" unless File.directory?("/dev/shm") && File.stat("/dev/shm").dev != File.stat(@tmpdir).dev

    db = active_test_db_config
    source_db = unique_database_name("ecommerce_src_snap")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{source_db};")
    storage = File.join(@tmpdir, "live_storage")
    FileUtils.mkdir_p(File.join(storage, "ab", "cd"))
    File.write(File.join(storage, "ab", "cd", "upload_blob"), "IMAGE_BYTES")
    vault = Dir.mktmpdir("carty_vault_", "/dev/shm")
    fake_bin = File.join(@tmpdir, "bin")
    probe = File.join(@tmpdir, "tar_probe")
    real_tar = ENV.fetch("PATH").split(":").map { |dir| File.join(dir, "tar") }.find { |path| File.executable?(path) }
    FileUtils.mkdir_p(fake_bin)
    File.write(File.join(fake_bin, "tar"), <<~SH)
      #!/bin/sh
      dir=""; prev=""
      for arg in "$@"; do [ "$prev" = "-C" ] && dir="$arg"; prev="$arg"; done
      [ -n "$dir" ] && find "$dir" -type f -exec stat -c '%h %n' {} + >> "#{probe}"
      exec #{real_tar} "$@"
    SH
    File.chmod(0o755, File.join(fake_bin, "tar"))

    env = {
      "DB_HOST" => db[:host], "DB_PORT" => db[:port], "DB_USER" => db[:user], "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "", "DB_NAME" => source_db, "STORAGE_DIR" => storage, "BACKUP_DIR" => vault,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32), "BACKUP_OFFSITE_REQUIRED" => "false", "PATH" => "#{fake_bin}:#{ENV.fetch('PATH')}",
    }
    out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "backup")
    assert status.success?, "Backup failed: #{err}\n#{out}"

    archived = File.read(probe).lines.find { |line| line.include?("upload_blob") }
    assert archived, "the upload was archived"
    assert_equal "2", archived.split.first, "the upload was hardlinked into the snapshot, not copied"
    assert_equal ["ab"], Dir.children(storage), "no snapshot is left in the storage directory"
  ensure
    FileUtils.rm_rf(vault) if vault
  end

  test "a snapshot left by a killed backup is removed by the next backup, and not archived" do
    db = active_test_db_config
    source_db = unique_database_name("ecommerce_src_stale")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{source_db};")
    storage = File.join(@tmpdir, "live_storage")
    FileUtils.mkdir_p(File.join(storage, "ab"))
    File.write(File.join(storage, "ab", "upload_blob"), "IMAGE_BYTES")
    stale = File.join(storage, ".carty_backup_snapshot_20260101_000000_123")
    FileUtils.mkdir_p(File.join(stale, "zz"))
    File.write(File.join(stale, "zz", "deleted_upload"), "STILL_HOLDING_SPACE")
    vault = File.join(@tmpdir, "vault")
    key = SecureRandom.hex(32)

    env = {
      "DB_HOST" => db[:host], "DB_PORT" => db[:port], "DB_USER" => db[:user], "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "", "DB_NAME" => source_db, "STORAGE_DIR" => storage, "BACKUP_DIR" => vault,
      "BACKUP_ENCRYPTION_KEY" => key, "BACKUP_OFFSITE_REQUIRED" => "false",
    }
    out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "backup")
    assert status.success?, "Backup failed: #{err}\n#{out}"

    assert_equal ["ab"], Dir.children(storage), "the leftover snapshot is gone"
    archive = Dir.glob(File.join(vault, "carty_storage_*.tar.gz.enc")).sole
    plain = File.join(@tmpdir, "storage.tar.gz")
    _, dec_err, dec_status = Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => key }, "ruby", File.expand_path("../../script/backup_crypto.rb", __dir__), "decrypt", archive, plain)
    assert dec_status.success?, dec_err
    listing, = Open3.capture3("tar", "-tzf", plain)
    assert_includes listing, "upload_blob"
    assert_not_includes listing, "deleted_upload"
  end

  test "a backup whose offsite copy fails releases its lock on a system without flock" do
    db = active_test_db_config
    source_db = unique_database_name("ecommerce_src_offsite_fail")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{source_db};")
    storage = File.join(@tmpdir, "live_storage")
    FileUtils.mkdir_p(storage)
    vault = File.join(@tmpdir, "vault")

    # The same PATH without flock, so the script takes its mkdir lock (as on macOS).
    bin = File.join(@tmpdir, "bin_without_flock")
    FileUtils.mkdir_p(bin)
    ENV.fetch("PATH").split(":").reverse_each do |dir|
      Dir.children(dir).each { |name| FileUtils.ln_sf(File.join(dir, name), File.join(bin, name)) unless name == "flock" }
    rescue SystemCallError
      next
    end

    env = {
      "DB_HOST" => db[:host], "DB_PORT" => db[:port], "DB_USER" => db[:user], "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "", "DB_NAME" => source_db, "STORAGE_DIR" => storage, "BACKUP_DIR" => vault,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32), "BACKUP_OFFSITE_REQUIRED" => "false",
      "BACKUP_OFFSITE_COMMAND" => "false", "PATH" => bin,
    }
    _out, err, status = Open3.capture3(env, "/bin/bash", BACKUP_SCRIPT, "backup")

    assert_not status.success?, "the backup reports the failed offsite copy"
    assert_match(/Offsite replication failed/, err)
    assert_empty Dir.glob(File.join(vault, "*.lock_d"), File::FNM_DOTMATCH), "the lock was left behind"
  end

  # ============================================================================
  # OPS-05 Phase A: S3StorageProvider Unit Tests
  # ============================================================================

  test "s3_storage_provider initializes with custom endpoint and forces path style" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(
      bucket_name: "test-bucket",
      endpoint: "http://127.0.0.1:9000",
      region: "us-west-2"
    )
    assert_equal "test-bucket", provider.bucket_name
    assert_equal "us-west-2", provider.region
    assert_equal "http://127.0.0.1:9000", provider.endpoint
    assert_equal "http://127.0.0.1:9000", provider.client.config.endpoint.to_s
    assert provider.client.config.force_path_style
  end

  test "s3_storage_provider redacts AWS secrets and access keys in error messages" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(bucket_name: "dummy-bucket", endpoint: "http://127.0.0.1:9999")
    secret = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
    access_key = "AKIAIOSFODNN7EXAMPLE"

    raw_err = "Request failed for credentials #{access_key} with secret #{secret} on S3"
    sanitized = provider.send(:sanitize_error, raw_err)

    assert_not_includes sanitized, secret
    assert_not_includes sanitized, access_key
    assert_includes sanitized, "[REDACTED_SECRET]"
    assert_includes sanitized, "[REDACTED_ACCESS_KEY]"
  end

  test "s3_storage_provider upload and download roundtrip with stubbed client" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(bucket_name: "test-bucket", endpoint: "http://127.0.0.1:9000", stub_responses: true)

    # Enable stubbing on the client
    provider.client.stub_responses(:put_object, {})
    provider.client.stub_responses(:head_object, { content_length: 24 })
    provider.client.stub_responses(:get_object, { body: "MOCK_S3_PAYLOAD_CONTENT" })

    local_file = File.join(@tmpdir, "upload_test.txt")
    File.write(local_file, "MOCK_S3_PAYLOAD_CONTENT")

    upload_res = provider.upload_file(local_file, "backups/upload_test.txt")
    assert upload_res[:success]
    assert_equal "backups/upload_test.txt", upload_res[:key]
    assert_equal Digest::SHA256.file(local_file).hexdigest, upload_res[:checksum]

    download_target = File.join(@tmpdir, "download_test.txt")
    download_res = provider.download_file("backups/upload_test.txt", download_target)
    assert download_res[:success]
    assert File.exist?(download_target)
    assert_equal "MOCK_S3_PAYLOAD_CONTENT", File.read(download_target)
  end

  test "s3_storage_provider abort_incomplete_multipart_uploads cleans up stale uploads" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(bucket_name: "test-bucket", endpoint: "http://127.0.0.1:9000", stub_responses: true)

    stale_time = Time.now.utc - 100_000
    fresh_time = Time.now.utc - 100

    provider.client.stub_responses(:list_multipart_uploads, {
      uploads: [
        { key: "backups/stale_file.tar.gz.enc", upload_id: "stale-1", initiated: stale_time },
        { key: "backups/fresh_file.tar.gz.enc", upload_id: "fresh-1", initiated: fresh_time },
      ],
    })
    provider.client.stub_responses(:abort_multipart_upload, {})

    aborted = provider.abort_incomplete_multipart_uploads(older_than_seconds: 86_400)
    assert_equal 1, aborted
  end

  test "s3_storage_provider latest_backup_timestamp finds newest manifest timestamp" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(bucket_name: "test-bucket", endpoint: "http://127.0.0.1:9000", stub_responses: true)

    provider.client.stub_responses(:list_objects_v2, {
      contents: [
        { key: "carty_manifest_20261020_120000.json.enc", size: 100, last_modified: Time.now.utc - 86400 },
        { key: "carty_manifest_20261024_153000.json.enc", size: 100, last_modified: Time.now.utc },
        { key: "carty_manifest_20261022_090000.json.enc", size: 100, last_modified: Time.now.utc - 40000 },
      ],
    })

    assert_equal "20261024_153000", provider.latest_backup_timestamp
  end

  # ============================================================================
  # OPS-05 Phase A: BackupManifest Tests
  # ============================================================================

  test "backup_manifest generates manifest with checksums, sizes, and key fingerprint" do
    require_relative "../../script/backup_manifest"

    db_plain = File.join(@tmpdir, "db.dump")
    db_enc = File.join(@tmpdir, "carty_backup_20261025_010000.sql.gz.enc")
    storage_plain = File.join(@tmpdir, "storage.tar")
    storage_enc = File.join(@tmpdir, "carty_storage_20261025_010000.tar.gz.enc")
    manifest_out = File.join(@tmpdir, "manifest.json")

    File.write(db_plain, "plaintext_db_content")
    File.write(db_enc, "encrypted_db_content")
    File.write(storage_plain, "plaintext_storage_content")
    File.write(storage_enc, "encrypted_storage_content")

    test_key = SecureRandom.hex(32)
    expected_fp = Digest::SHA256.hexdigest(Digest::SHA256.digest(test_key))[0..15]

    manifest = with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      BackupManifest.generate(manifest_out, db_plain, db_enc, storage_plain, storage_enc)
    end

    assert File.exist?(manifest_out)
    assert_equal "1.0", manifest["version"]
    assert_equal "carty_backup_20261025_010000.sql.gz.enc", manifest["database"]["archive_filename"]
    assert_equal Digest::SHA256.file(db_plain).hexdigest, manifest["database"]["plaintext_sha256"]
    assert_equal Digest::SHA256.file(db_enc).hexdigest, manifest["database"]["encrypted_sha256"]
    assert_equal expected_fp, manifest["crypto"]["key_fingerprint"]

    # Verify encrypted archives pass verification
    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      assert BackupManifest.verify_encrypted(manifest_out, db_enc, storage_enc)
    end
  end

  test "backup_manifest strictly rejects swapped or tampered encrypted archives" do
    require_relative "../../script/backup_manifest"

    db_plain = File.join(@tmpdir, "db.dump")
    db_enc = File.join(@tmpdir, "carty_backup_20261025_020000.sql.gz.enc")
    storage_plain = File.join(@tmpdir, "storage.tar")
    storage_enc = File.join(@tmpdir, "carty_storage_20261025_020000.tar.gz.enc")
    manifest_out = File.join(@tmpdir, "manifest.json")

    File.write(db_plain, "plaintext_db_content")
    File.write(db_enc, "encrypted_db_content")
    File.write(storage_plain, "plaintext_storage_content")
    File.write(storage_enc, "encrypted_storage_content")

    test_key = SecureRandom.hex(32)
    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      BackupManifest.generate(manifest_out, db_plain, db_enc, storage_plain, storage_enc)
    end

    # Case A: Swapped archive (pass storage archive where db archive was expected)
    err = assert_raises(RuntimeError) do
      with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
        BackupManifest.verify_encrypted(manifest_out, storage_enc, storage_enc)
      end
    end
    assert_match(/DATABASE FILENAME MISMATCH/, err.message)

    # Case B: Mutated archive with same filename
    mutated_db_enc = File.join(@tmpdir, "carty_backup_20261025_020000.sql.gz.enc")
    File.write(mutated_db_enc, "corrupted_archive_data")

    err = assert_raises(RuntimeError) do
      with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
        BackupManifest.verify_encrypted(manifest_out, mutated_db_enc, storage_enc)
      end
    end
    assert_match(/DATABASE ARCHIVE CORRUPTION\/TAMPERING/, err.message)
  end

  test "backup_manifest strictly rejects wrong key fingerprint before touching archives" do
    require_relative "../../script/backup_manifest"

    db_plain = File.join(@tmpdir, "db.dump")
    db_enc = File.join(@tmpdir, "carty_backup_20261025_030000.sql.gz.enc")
    manifest_out = File.join(@tmpdir, "manifest.json")

    File.write(db_plain, "db_plain")
    File.write(db_enc, "db_enc")

    key_1 = SecureRandom.hex(32)
    key_2 = SecureRandom.hex(32)

    with_env("BACKUP_ENCRYPTION_KEY" => key_1) do
      BackupManifest.generate(manifest_out, db_plain, db_enc, nil, nil)
    end

    err = assert_raises(RuntimeError) do
      with_env("BACKUP_ENCRYPTION_KEY" => key_2) do
        BackupManifest.verify_encrypted(manifest_out, db_enc)
      end
    end
    assert_match(/KEY FINGERPRINT MISMATCH/, err.message)
  end

  # ============================================================================
  # OPS-05 Phase A: BackupNotifier Webhook Tests
  # ============================================================================

  test "backup_notifier delivers sanitized payload to webhook" do
    require_relative "../../script/backup_notifier"

    received_payload = nil
    app = ->(env) {
      body = env["rack.input"].read
      received_payload = JSON.parse(body)
      [200, { "content-type" => "application/json" }, ['{"status":"ok"}']]
    }

    server_socket = TCPServer.new("127.0.0.1", 0)
    port = server_socket.addr[1]
    server_socket.close

    server = Puma::Server.new(app)
    server.add_tcp_listener "127.0.0.1", port
    server.run

    webhook_url = "http://127.0.0.1:#{port}/backup-alert"

    secret_key = SecureRandom.hex(32)
    aws_secret = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"

    success = BackupNotifier.notify(
      "success",
      "Backup finished for credentials #{aws_secret} key #{secret_key}",
      details: { "raw_key" => secret_key, "db_url" => "postgres://user:super_secret_pw@db:5432/carty" },
      webhook_url: webhook_url
    )

    server.stop(true)

    assert success
    assert_not_nil received_payload
    assert_equal "carty.backup.success", received_payload["event"]
    assert_equal "success", received_payload["status"]

    # Assert secret redaction in message and details
    assert_not_includes received_payload["message"], aws_secret
    assert_not_includes received_payload["message"], secret_key
    assert_not_includes received_payload["details"]["raw_key"], secret_key
    assert_not_includes received_payload["details"]["db_url"], "super_secret_pw"
    assert_includes received_payload["details"]["db_url"], "[REDACTED_PASSWORD]"
  end

  test "backup_notifier delivery failure is observable and fails closed when required" do
    require_relative "../../script/backup_notifier"

    nonexistent_webhook = "http://127.0.0.1:54321/dead-endpoint"

    with_env("BACKUP_NOTIFICATION_REQUIRED" => "false") do
      _out, err = capture_io do
        res = BackupNotifier.notify("failure", "Snapshot failed", webhook_url: nonexistent_webhook)
        assert_not res, "Should return false on connection failure"
      end
      assert_match(/Failed to deliver backup notification to webhook/, err)
    end

    with_env("BACKUP_NOTIFICATION_REQUIRED" => "true") do
      _out, err = capture_io do
        res = BackupNotifier.notify("failure", "Snapshot failed", webhook_url: nonexistent_webhook)
        assert_not res, "Should fail closed when BACKUP_NOTIFICATION_REQUIRED is true"
      end
      assert_match(/BACKUP_NOTIFICATION_REQUIRED is set/, err)
    end
  end

  # ============================================================================
  # OPS-05 Phase B: Isolated Restoration Drill & Metrics (RTO / RPO)
  # ============================================================================

  test "Phase B: Isolated complete disaster recovery drill with manifest verification and RTO/RPO measurement" do
    # Acquire exclusive lock to enforce true isolation during the timed disaster recovery drill,
    # preventing concurrent parallel test workers from thrashing database I/O and skewing RTO measurement.
    @dr_lock_file&.flock(File::LOCK_UN) rescue nil
    @dr_lock_file&.flock(File::LOCK_EX)

    db = active_test_db_config

    drill_src_db = unique_database_name("carty_drill_src")
    drill_target_db = unique_database_name("carty_drill_target")
    test_key = SecureRandom.hex(32)

    src_storage = File.join(@tmpdir, "drill_src_storage")
    dst_storage = File.join(@tmpdir, "drill_dst_storage")
    vault_dir = File.join(@tmpdir, "drill_vault")
    FileUtils.mkdir_p(src_storage)
    FileUtils.mkdir_p(dst_storage)
    FileUtils.mkdir_p(vault_dir)

    # 1. Populate source database with production-like schema, tenant record, and sentinel transaction
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{drill_src_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", drill_src_db,
      "-c", %{
        CREATE TABLE schema_migrations (version varchar primary key);
        INSERT INTO schema_migrations (version) VALUES ('20261024220000');

        CREATE TABLE customers (id serial primary key, email text, created_at timestamp default now());
        INSERT INTO customers (email) VALUES ('dr_test_customer@carty.test');

        CREATE TABLE orders (id serial primary key, order_number text, total_cents integer);
        INSERT INTO orders (order_number, total_cents) VALUES ('ORD-DR-001', 9999);

        CREATE TABLE sentinel_audit (id serial primary key, checkpoint text, recorded_at timestamp default now());
        INSERT INTO sentinel_audit (checkpoint) VALUES ('CANARY_POINT_IN_TIME_RPO_VALIDATED');
      }
    )

    # 2. Populate source storage with product blob and compute checksum
    sample_blob = File.join(src_storage, "product_variant_image.webp")
    File.write(sample_blob, "AUTHORITATIVE_PRODUCT_IMAGE_BYTES_#{SecureRandom.hex(64)}")
    expected_blob_sha = Digest::SHA256.file(sample_blob).hexdigest

    start_backup_time = Time.zone.now

    # 3. Execute backup producing DB archive, storage archive, and encrypted manifest
    env_backup = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "POSTGRES_DB" => drill_src_db,
      "DATABASE_URL" => "postgresql://#{db[:user]}:#{db[:password]}@#{db[:host]}:#{db[:port]}/#{drill_src_db}",
      "STORAGE_DIR" => src_storage,
      "BACKUP_DIR" => vault_dir,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "BACKUP_OFFSITE_REQUIRED" => "false",
      "BACKUP_MODE" => "online",
    }

    out_b, err_b, status_b = Open3.capture3(env_backup, "bash", BACKUP_SCRIPT, "backup")
    assert status_b.success?, "Disaster recovery backup failed:\n#{err_b}\n#{out_b}"

    backup_duration = Time.zone.now - start_backup_time

    # Verify all 3 encrypted artifacts exist
    db_archives = Dir.glob(File.join(vault_dir, "carty_backup_*.sql.gz.enc"))
    storage_archives = Dir.glob(File.join(vault_dir, "carty_storage_*.tar.gz.enc"))
    manifest_archives = Dir.glob(File.join(vault_dir, "carty_manifest_*.json.enc"))

    assert_equal 1, db_archives.size, "Database archive must exist"
    assert_equal 1, storage_archives.size, "Storage archive must exist"
    assert_equal 1, manifest_archives.size, "Cryptographic manifest archive must exist"

    # 4. Disaster Simulation: Corrupt and wipe source data
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", drill_src_db, "-c", "UPDATE sentinel_audit SET checkpoint = 'CORRUPTED_AFTER_FAILURE'; DROP TABLE orders;")
    File.write(sample_blob, "DESTROYED_OR_CORRUPTED_BYTES")

    # 5. Measure Recovery Time Objective (RTO) and execute restoration drill
    start_restore_time = Time.zone.now

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => drill_target_db,
      "TARGET_STORAGE_DIR" => dst_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    out_r, err_r, status_r = Open3.capture3(
      env_restore,
      "bash", BACKUP_SCRIPT, "restore",
      db_archives.first, storage_archives.first, manifest_archives.first
    )
    assert status_r.success?, "Disaster recovery restore failed:\n#{err_r}\n#{out_r}"

    rto_seconds = Time.zone.now - start_restore_time

    # 6. Verify restored database integrity
    chk, _, st_chk = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", drill_target_db,
      "-t", "-A", "-c", "SELECT checkpoint FROM sentinel_audit;"
    )
    assert st_chk.success?
    assert_equal "CANARY_POINT_IN_TIME_RPO_VALIDATED", chk.strip

    orders_count, _, _ = Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", drill_target_db,
      "-t", "-A", "-c", "SELECT count(*) FROM orders;"
    )
    assert_equal "1", orders_count.strip

    # 7. Verify restored storage integrity
    restored_blob = File.join(dst_storage, "product_variant_image.webp")
    assert File.exist?(restored_blob)
    assert_equal expected_blob_sha, Digest::SHA256.file(restored_blob).hexdigest

    # 8. Record and assert RTO and RPO metrics
    puts "\n========================================================================"
    puts " [Disaster Recovery Drill Evidence - Phase B]"
    puts "   - Backup Time:               #{backup_duration.round(3)}s"
    puts "   - Recovery Time (RTO):       #{rto_seconds.round(3)}s"
    puts "   - Recovery Point (RPO):      Point-in-time exact (< #{backup_duration.round(1)}s data age)"
    puts "   - Database Schema Restored:  Yes (tables verified: schema_migrations, customers, orders, sentinel_audit)"
    puts "   - Active Storage Restored:   Yes (SHA-256 match: #{expected_blob_sha[0..15]}...)"
    puts "   - Cryptographic Manifest:    Verified (Key fingerprint, ciphertext SHA-256, plaintext SHA-256)"
    puts "========================================================================\n"

    rto_budget = ENV.fetch("BACKUP_DRILL_RTO_SECONDS", "30").to_f # CI runners are slower and less even than a laptop
    assert rto_seconds < rto_budget, "RTO for isolated restoration drill must be under #{rto_budget.round} seconds (actual: #{rto_seconds}s)"
  end

  test "s3_storage_provider check_connection role verification with stubbed client" do
    require_relative "../../script/s3_storage_provider"
    provider = S3StorageProvider.new(bucket_name: "test-bucket", endpoint: "http://127.0.0.1:9000", stub_responses: true)

    # 1. Uploader role succeeds when list_multipart_uploads succeeds
    provider.client.stub_responses(:list_multipart_uploads, { uploads: [] })
    assert provider.check_connection(:uploader)

    # 2. Uploader role fails when list_multipart_uploads raises AccessDenied
    provider.client.stub_responses(:list_multipart_uploads, "AccessDenied")
    assert_not provider.check_connection(:uploader)

    # 3. Reader role succeeds when list_objects_v2 succeeds
    provider.client.stub_responses(:list_objects_v2, { contents: [] })
    assert provider.check_connection(:reader)

    # 4. Reader role fails when list_objects_v2 raises AccessDenied
    provider.client.stub_responses(:list_objects_v2, "AccessDenied")
    assert_not provider.check_connection(:reader)
  end

  test "backup_notifier CLI operates standalone and redacts sensitive data" do
    notifier_script = File.expand_path("../../script/backup_notifier.rb", __dir__)
    sensitive_token = "ultra_secret_api_key_#{SecureRandom.hex(16)}"
    db_pass = "my_db_secret_pass"

    details_json = JSON.generate({ "api_token" => sensitive_token, "database_url" => "postgres://app:#{db_pass}@host:5432/carty" })

    env = {
      "BACKUP_NOTIFICATION_REQUIRED" => "false",
      "BACKUP_NOTIFICATION_WEBHOOK_URL" => "",
    }

    out, err, status = Open3.capture3(env, "ruby", notifier_script, "info", "Testing notification for token #{sensitive_token}", details_json)

    assert status.success?, "Notifier CLI must exit successfully when notification is not required: #{err}"
    combined = "#{out}\n#{err}"
    assert_not_includes combined, sensitive_token, "Notifier CLI output must redact tokens"
    assert_not_includes combined, db_pass, "Notifier CLI output must redact database passwords"
  end

  test "restore command fails closed when pg_restore produces zero tables" do
    db = active_test_db_config
    target_db = unique_database_name("carty_zero_tables_test")
    test_key = SecureRandom.hex(32)

    # Create a dummy dump file that is valid gzip but empty (no schema or tables)
    empty_gz = File.join(@tmpdir, "empty_dump.sql.gz")
    Zlib::GzipWriter.open(empty_gz) { |gz| gz.write("-- Empty SQL dump\n") }

    empty_enc = File.join(@tmpdir, "carty_backup_zero_tables.sql.gz.enc")
    _out, err_enc, status_enc = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "encrypt", empty_gz, empty_enc
    )
    assert status_enc.success?, "Failed to encrypt dummy dump: #{err_enc}"

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "ALLOW_UNVERIFIED_RESTORE" => "yes",
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", empty_enc)
    assert_not status.success?, "Restore must fail closed when 0 tables are created"
    assert_match(/Database restore produced 0 tables in (staging|target) database/, err)
  end

  test "staged restore failure preserves pre-existing target database untouched" do
    db = active_test_db_config
    target_db = unique_database_name("carty_staging_guard_test")
    test_key = SecureRandom.hex(32)

    # 1. Populate pre-existing target database with canary table
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE canary_vault (token text); INSERT INTO canary_vault (token) VALUES ('CANARY_PRESERVED_ACROSS_FAILURE');"
    )

    # 2. Create valid database dump
    src_db = unique_database_name("carty_staging_src")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{src_db}; CREATE TABLE items (id serial);")
    valid_dump = File.join(@tmpdir, "valid_dump.dump")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db, "-Fc", "-f", valid_dump)

    valid_db_enc = File.join(@tmpdir, "carty_backup_valid.sql.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", valid_dump, valid_db_enc)

    # 3. Create corrupted storage archive that will fail during tar extraction
    bad_tar = File.join(@tmpdir, "bad_storage.tar.gz")
    File.write(bad_tar, "NOT_A_VALID_GZIP_OR_TAR_CORRUPTED_STREAM")
    bad_storage_enc = File.join(@tmpdir, "carty_storage_bad.tar.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", bad_tar, bad_storage_enc)

    # 4. Generate valid manifest for this archive pair
    manifest_plain = File.join(@tmpdir, "manifest.json")
    manifest_enc = File.join(@tmpdir, "carty_manifest_test.json.enc")
    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      require_relative "../../script/backup_manifest"
      BackupManifest.generate(manifest_plain, valid_dump, valid_db_enc, bad_tar, bad_storage_enc)
    end
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", manifest_plain, manifest_enc)

    # 5. Attempt restore into existing target database with CONFIRM_DESTRUCTIVE_RESTORE=yes
    target_storage = File.join(@tmpdir, "target_storage")
    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", valid_db_enc, bad_storage_enc, manifest_enc)
    assert_not status.success?, "Restore must fail when storage extraction fails: #{err}"

    # 6. Verify that the pre-existing target database was NOT destroyed and retains the canary row!
    chk, _, st = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT token FROM canary_vault;")
    assert st.success?, "Pre-existing target database must remain intact"
    assert_equal "CANARY_PRESERVED_ACROSS_FAILURE", chk.strip, "Canary data in target database must survive failed restore"
  end

  test "restore fails closed when active storage blobs in database are missing from disk" do
    db = active_test_db_config
    src_db = unique_database_name("carty_blob_src")
    target_db = unique_database_name("carty_blob_target")
    test_key = SecureRandom.hex(32)

    # 1. Create source database with active_storage_blobs record
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{src_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db,
      "-c", %{
        CREATE TABLE active_storage_blobs (id serial primary key, key text, filename text);
        CREATE TABLE active_storage_attachments (id serial primary key, blob_id integer references active_storage_blobs(id));
        INSERT INTO active_storage_blobs (key, filename) VALUES ('missing_on_disk_key_12345', 'product.png');
        INSERT INTO active_storage_attachments (blob_id) VALUES (1);
      }
    )

    db_dump = File.join(@tmpdir, "blobs_db.dump")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db, "-Fc", "-f", db_dump)
    db_enc = File.join(@tmpdir, "carty_backup_blobs.sql.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", db_dump, db_enc)

    # 2. Create empty storage tarball (missing the blob referenced in DB)
    empty_storage_dir = File.join(@tmpdir, "empty_storage")
    FileUtils.mkdir_p(empty_storage_dir)
    storage_tar = File.join(@tmpdir, "empty_storage.tar.gz")
    Open3.capture3("tar", "-czf", storage_tar, "-C", empty_storage_dir, ".")
    storage_enc = File.join(@tmpdir, "carty_storage_blobs.tar.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", storage_tar, storage_enc)

    # 3. Generate manifest
    manifest_plain = File.join(@tmpdir, "manifest_blobs.json")
    manifest_enc = File.join(@tmpdir, "carty_manifest_blobs.json.enc")
    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      require_relative "../../script/backup_manifest"
      BackupManifest.generate(manifest_plain, db_dump, db_enc, storage_tar, storage_enc)
    end
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", manifest_plain, manifest_enc)

    target_storage = File.join(@tmpdir, "target_blob_storage")
    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc, storage_enc, manifest_enc)
    assert_not status.success?, "Restore must fail when blobs referenced in DB are missing on disk"
    assert_match(/Active Storage blob.*referenced in database are missing from restored storage directory/, err)
  end

  test "restore fails closed when schema migration version does not match manifest" do
    db = active_test_db_config
    src_db = unique_database_name("carty_mig_src")
    target_db = unique_database_name("carty_mig_target")
    test_key = SecureRandom.hex(32)

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{src_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db,
      "-c", "CREATE TABLE schema_migrations (version text primary key); INSERT INTO schema_migrations (version) VALUES ('20261024220000');"
    )

    db_dump = File.join(@tmpdir, "mig_db.dump")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db, "-Fc", "-f", db_dump)
    db_enc = File.join(@tmpdir, "carty_backup_mig.sql.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", db_dump, db_enc)

    # Generate manifest with a tampered/mismatched expected migration version
    manifest_plain = File.join(@tmpdir, "manifest_mig.json")
    meta_json = File.join(@tmpdir, "meta_mig.json")
    File.write(meta_json, JSON.generate({ "latest_migration" => "20990101000000", "table_count" => 1 }))

    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      require_relative "../../script/backup_manifest"
      BackupManifest.generate(manifest_plain, db_dump, db_enc, nil, nil, metadata_file: meta_json)
    end

    manifest_enc = File.join(@tmpdir, "carty_manifest_mig.json.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", manifest_plain, manifest_enc)

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc, "", manifest_enc)
    assert_not status.success?, "Restore must fail when schema migration version differs from manifest"
    assert_match(/Schema migration mismatch/, err)
  end

  # --- Helper for Cutover and Promotion Failure Tests ---

  def create_test_backup_pair(db, test_key, options = {})
    src_db = options[:src_db] || unique_database_name("carty_src")
    table_name = options[:table_name] || "items"
    record_value = options[:record_value] || "new_generation_item"

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{src_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db,
      "-c", %{
        CREATE TABLE schema_migrations (version text primary key);
        INSERT INTO schema_migrations (version) VALUES ('20261024220000');
        CREATE TABLE #{table_name} (id serial primary key, name text);
        INSERT INTO #{table_name} (name) VALUES ('#{record_value}');
      }
    )

    db_dump = File.join(@tmpdir, "backup_#{src_db}.dump")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "pg_dump", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", src_db, "-Fc", "-f", db_dump)
    db_enc = File.join(@tmpdir, "carty_backup_#{src_db}.sql.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", db_dump, db_enc)

    storage_dir = File.join(@tmpdir, "storage_#{src_db}")
    FileUtils.mkdir_p(storage_dir)
    storage_file = options[:storage_file] || "new_blob.txt"
    storage_content = options[:storage_content] || "new generation storage content"
    File.write(File.join(storage_dir, storage_file), storage_content)

    storage_tar = File.join(@tmpdir, "storage_#{src_db}.tar.gz")
    Open3.capture3("tar", "-czf", storage_tar, "-C", storage_dir, ".")
    storage_enc = File.join(@tmpdir, "carty_storage_#{src_db}.tar.gz.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", storage_tar, storage_enc)

    manifest_plain = File.join(@tmpdir, "manifest_#{src_db}.json")
    manifest_enc = File.join(@tmpdir, "carty_manifest_#{src_db}.json.enc")
    with_env("BACKUP_ENCRYPTION_KEY" => test_key) do
      require_relative "../../script/backup_manifest"
      BackupManifest.generate(manifest_plain, db_dump, db_enc, storage_tar, storage_enc)
    end
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", manifest_plain, manifest_enc)

    {
      src_db: src_db,
      db_enc: db_enc,
      storage_enc: storage_enc,
      manifest_enc: manifest_enc,
      storage_file: storage_file,
      storage_content: storage_content,
    }
  end

  # --- Active Storage Exhaustive Integrity Verification Tests ---

  test "backup_manifest verify_blobs validates exhaustive layout and rejects symlinks unreadable and truncated files" do
    storage_dir = File.join(@tmpdir, "blobs_storage")
    FileUtils.mkdir_p(storage_dir)

    # 1. Valid nested blob (Rails disk service convention: storage/ab/cd/abcdef...)
    nested_dir = File.join(storage_dir, "ab", "cd")
    FileUtils.mkdir_p(nested_dir)
    nested_key = "abcdef1234567890"
    File.write(File.join(nested_dir, nested_key), "valid nested payload")

    # 2. Valid flat blob (legacy layout: storage/flatkey12345)
    flat_key = "flatkey12345"
    File.write(File.join(storage_dir, flat_key), "valid flat payload")

    # Verify both pass
    stream_ok = StringIO.new("#{nested_key}|20\n#{flat_key}|18\n")
    require_relative "../../script/backup_manifest"
    count = BackupManifest.verify_blobs(storage_dir, stream_ok)
    assert_equal 2, count

    # 3. Reject symlink
    symlink_key = "symlinkkey123"
    File.symlink(File.join(storage_dir, flat_key), File.join(storage_dir, symlink_key))
    stream_sym = StringIO.new("#{symlink_key}|18\n")
    err = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_sym)
    end
    assert_match(/Forbidden symlinks/, err.message)
    FileUtils.rm_f(File.join(storage_dir, symlink_key))

    # 4. Reject unreadable file (chmod 0000) when running as unprivileged user
    unreadable_key = "unreadablekey1"
    unreadable_file = File.join(storage_dir, unreadable_key)
    File.write(unreadable_file, "secret payload")
    FileUtils.chmod(0000, unreadable_file)
    stream_unr = StringIO.new("#{unreadable_key}|14\n")
    if File.readable?(unreadable_file)
      # Root process bypasses POSIX permission bits via CAP_DAC_OVERRIDE
      assert true
    else
      err = assert_raises(RuntimeError) do
        BackupManifest.verify_blobs(storage_dir, stream_unr)
      end
      assert_match(/Unreadable files/, err.message)
    end
    FileUtils.chmod(0644, unreadable_file)

    # 5. Reject zero-byte truncated file when byte_size > 0
    zero_key = "zerobytekey12"
    File.write(File.join(storage_dir, zero_key), "")
    stream_zero = StringIO.new("#{zero_key}|500\n")
    err = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_zero)
    end
    assert_match(/Zero-byte truncated files/, err.message)

    # 6. Reject path traversal key
    stream_trav = StringIO.new("../../etc/passwd|100\n")
    err = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_trav)
    end
    assert_match(/Invalid key formats/, err.message)
  end

  # --- Promotion & Failure Regression Tests ---

  test "restore cutover preserves and quarantines pre-existing target database and storage" do
    db = active_test_db_config
    target_db = unique_database_name("carty_cutover_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "new_generation_item")

    # Pre-create target database and storage representing existing service
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('old_generation_database');"
    )

    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "old_file.txt"), "old generation storage")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert status.success?, "Restore cutover should succeed when confirmed"

    # Verify promoted database has new data
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT name FROM items;")
    assert_equal "new_generation_item", out.strip

    # Verify promoted storage has new file and old file was replaced
    assert File.exist?(File.join(target_storage, "new_blob.txt"))
    assert_not File.exist?(File.join(target_storage, "old_file.txt"))

    # Verify no dangling rollback databases remain
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT datname FROM pg_database WHERE datname LIKE '#{target_db}_prerestore_%';")
    assert_empty out.strip, "Rollback quarantine database must be purged on successful commit"
  end

  test "quarantine database failure aborts without modifying target" do
    db = active_test_db_config
    target_db = unique_database_name("carty_qfail_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "new_value")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('intact_old_value');"
    )

    target_storage = File.join(@tmpdir, "target_storage_qfail")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "old_file.txt"), "intact old file")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_QUARANTINE_FAILURE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?, "Restore must abort if quarantining old target fails"
    assert_match(/Failed to rename existing target database to rollback quarantine/, err)

    # Original target DB is completely untouched
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM pre_sentinel;")
    assert_equal "intact_old_value", out.strip
    assert File.exist?(File.join(target_storage, "old_file.txt"))
  end

  test "staging db promotion failure rolls back quarantined database and storage" do
    db = active_test_db_config
    target_db = unique_database_name("carty_dbfail_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "new_value")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('original_preserved_value');"
    )

    target_storage = File.join(@tmpdir, "target_storage_dbfail")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "old_file.txt"), "original preserved storage")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_DB_PROMOTION_FAILURE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?, "Restore must fail when DB promotion fails"
    assert_match(/Failed to rename staging database to/, err)

    # Rollback must have reinstated original database and storage
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM pre_sentinel;")
    assert_equal "original_preserved_value", out.strip
    assert File.exist?(File.join(target_storage, "old_file.txt"))
  end

  test "storage promotion failure rolls back promoted database preventing split brain" do
    db = active_test_db_config
    target_db = unique_database_name("carty_split_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "new_split_brain_item")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('original_pre_restore_state');"
    )

    target_storage = File.join(@tmpdir, "target_storage_split")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "original_file.txt"), "original active storage")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_STORAGE_PROMOTION_FAILURE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?, "Restore must fail when storage promotion fails"
    assert_match(/Failed to move staging storage directory to/, err)

    # CRITICAL INVARIANT: target_db must NOT have new_split_brain_item. It must have rolled back to pre_sentinel!
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM pre_sentinel;")
    assert_equal "original_pre_restore_state", out.strip

    # Storage must have rolled back to original file
    assert File.exist?(File.join(target_storage, "original_file.txt"))
    assert_not File.exist?(File.join(target_storage, "new_blob.txt"))
  end

  test "process signal interruption between db and storage promotion triggers rollback" do
    db = active_test_db_config
    target_db = unique_database_name("carty_sig_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "interrupted_item")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('original_before_interrupt');"
    )

    target_storage = File.join(@tmpdir, "target_storage_sig")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "original_file.txt"), "original storage before interrupt")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_SIGNAL_AFTER_DB_PROMOTION" => "INT",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?, "Interrupted restore must exit non-zero"
    assert_match(/Initiating automatic rollback/, err)

    # Rollback must restore original DB and storage
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM pre_sentinel;")
    assert_equal "original_before_interrupt", out.strip
    assert File.exist?(File.join(target_storage, "original_file.txt"))
  end

  test "process crash and restart recovery via rollback_cutover" do
    db = active_test_db_config
    target_db = unique_database_name("carty_crash_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key, record_value: "crashed_item")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE pre_sentinel (value text); INSERT INTO pre_sentinel VALUES ('original_before_crash');"
    )

    target_storage = File.join(@tmpdir, "target_storage_crash")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "original_file.txt"), "original storage before crash")

    backup_dir = File.join(@tmpdir, "backup_vault")
    FileUtils.mkdir_p(backup_dir)

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_dir,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?, "Crashed restore must exit non-zero"

    # Durable state file must exist
    state_file = File.join(backup_dir, ".restore_cutover_#{target_db}.state")
    assert File.exist?(state_file), "Durable cutover state file must be preserved on disk after crash"
    state_contents = File.read(state_file)
    assert_match(/STATE=DB_PROMOTED/, state_contents)

    # Subsequent restore attempt must refuse to proceed due to existing state file
    _out_retry, err_retry, status_retry = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status_retry.success?
    assert_match(/Prior cutover state file detected/, err_retry)

    # Operator invokes rollback-cutover
    env_rollback = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_dir,
    }
    _out_rb, err_rb, status_rb = Open3.capture3(env_rollback, "bash", BACKUP_SCRIPT, "rollback-cutover", state_file)
    assert status_rb.success?, "rollback-cutover must succeed: #{err_rb}"

    # State file removed
    assert_not File.exist?(state_file)

    # Target database and storage restored to pre-crash generation
    out, _err, _status = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM pre_sentinel;")
    assert_equal "original_before_crash", out.strip
    assert File.exist?(File.join(target_storage, "original_file.txt"))
  end

  test "verify_blobs detects nonzero truncated files and oversized files" do
    storage_dir = File.join(@tmpdir, "blobs_storage_sizing")
    FileUtils.mkdir_p(storage_dir)
    require_relative "../../script/backup_manifest"

    key = "sizecheck12345"
    actual_content = "0123456789" # 10 bytes
    File.write(File.join(storage_dir, key), actual_content)

    # 1. Nonzero truncated (expected 20, actual 10)
    stream_truncated = StringIO.new("#{key}|20\n")
    err_trunc = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_truncated)
    end
    assert_match(/Size mismatched files/, err_trunc.message)
    assert_match(/expected 20B, got 10B/, err_trunc.message)

    # 2. Oversized (expected 5, actual 10)
    stream_oversized = StringIO.new("#{key}|5\n")
    err_over = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_oversized)
    end
    assert_match(/Size mismatched files/, err_over.message)
    assert_match(/expected 5B, got 10B/, err_over.message)

    # 3. Exact size passes (expected 10, actual 10)
    stream_exact = StringIO.new("#{key}|10\n")
    count = BackupManifest.verify_blobs(storage_dir, stream_exact)
    assert_equal 1, count
  end

  test "verify_blobs rejects malformed records and non-numeric sizes" do
    storage_dir = File.join(@tmpdir, "blobs_storage_malformed")
    FileUtils.mkdir_p(storage_dir)
    require_relative "../../script/backup_manifest"

    key = "validblobkey1"
    File.write(File.join(storage_dir, key), "content")

    # Missing pipe / malformed format
    stream_malformed = StringIO.new("just_a_key_without_pipe\n")
    err = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_malformed)
    end
    assert_match(/Malformed records/, err.message)

    # Non-numeric size
    stream_bad_size = StringIO.new("#{key}|not_a_number\n")
    err_size = assert_raises(RuntimeError) do
      BackupManifest.verify_blobs(storage_dir, stream_bad_size)
    end
    assert_match(/Malformed records/, err_size.message)
  end

  test "verify_blobs streams large datasets with bounded memory" do
    storage_dir = File.join(@tmpdir, "blobs_storage_streaming")
    FileUtils.mkdir_p(storage_dir)
    require_relative "../../script/backup_manifest"

    # Create 50 distinct blob files
    50.times do |i|
      k = "streamkey#{i.to_s.rjust(5, '0')}"
      File.write(File.join(storage_dir, k), "chunk_#{i}")
    end

    # Build a 500-line stream referencing those 50 files repeatedly
    lines = []
    500.times do |i|
      k = "streamkey#{(i % 50).to_s.rjust(5, '0')}"
      expected_len = "chunk_#{i % 50}".bytesize
      lines << "#{k}|#{expected_len}\n"
    end

    stream = StringIO.new(lines.join)
    count = BackupManifest.verify_blobs(storage_dir, stream)
    assert_equal 500, count
  end

  test "restore cutover state file records VERSION and uses 0600 permissions" do
    db = active_test_db_config
    target_db = unique_database_name("carty_perm_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key)

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")

    target_storage = File.join(@tmpdir, "target_storage_perm")
    FileUtils.mkdir_p(target_storage)

    backup_dir = File.join(@tmpdir, "backup_vault_perm")
    FileUtils.mkdir_p(backup_dir)

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_dir,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], backup[:manifest_enc])
    assert_not status.success?

    state_file = File.join(backup_dir, ".restore_cutover_#{target_db}.state")
    assert File.exist?(state_file), "State file must exist"

    state_content = File.read(state_file)
    assert_match(/VERSION=1/, state_content)
    assert_match(/TARGET_DB=#{target_db}/, state_content)

    mode = sprintf("%o", File.stat(state_file).mode & 0777)
    assert_equal "600", mode, "Cutover state file must be restricted to 0600 permissions"
  end

  test "rollback_cutover rejects malformed or corrupted state files failing closed" do
    backup_dir = File.join(@tmpdir, "rollback_corrupt_vault")
    FileUtils.mkdir_p(backup_dir)

    # 1. Empty state file
    empty_sf = File.join(backup_dir, ".restore_cutover_empty.state")
    File.write(empty_sf, "")

    env = { "BACKUP_DIR" => backup_dir }
    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", empty_sf)
    assert_not status.success?, "Rollback must fail on empty state file"
    assert_match(/empty or corrupted/i, err)
    assert File.exist?(empty_sf), "Corrupted state file must NOT be deleted"

    # 2. State file with unknown state
    unknown_sf = File.join(backup_dir, ".restore_cutover_unknown.state")
    File.write(unknown_sf, <<~STATE)
      VERSION=1
      TARGET_DB=valid_db_1
      STAGING_DB=valid_db_1_staging_123
      ROLLBACK_DB=valid_db_1_prerestore_123
      TARGET_STORAGE=/tmp/storage
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=INVALID_PHASE_XYZ
    STATE

    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", unknown_sf)
    assert_not status.success?
    assert_match(/Invalid or unsupported STATE/i, err)
    assert File.exist?(unknown_sf), "Unknown state file must be preserved for investigation"

    # 3. State file with duplicate keys
    dup_sf = File.join(backup_dir, ".restore_cutover_dup.state")
    File.write(dup_sf, <<~STATE)
      VERSION=1
      TARGET_DB=valid_db_1
      TARGET_DB=valid_db_2
      STAGING_DB=valid_db_1_staging_123
      ROLLBACK_DB=valid_db_1_prerestore_123
      TARGET_STORAGE=/tmp/storage
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", dup_sf)
    assert_not status.success?
    assert_match(/Duplicate key 'TARGET_DB'/, err)
  end

  test "rollback_cutover strictly rejects state file with SQL injection or system catalogs" do
    backup_dir = File.join(@tmpdir, "rollback_inj_vault")
    FileUtils.mkdir_p(backup_dir)

    # 1. SQL injection in database name
    inj_sf = File.join(backup_dir, ".restore_cutover_inj.state")
    File.write(inj_sf, <<~STATE)
      VERSION=1
      TARGET_DB=carty; DROP TABLE users;--
      STAGING_DB=carty_staging_123
      ROLLBACK_DB=carty_prerestore_123
      TARGET_STORAGE=/tmp/storage
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    env = { "BACKUP_DIR" => backup_dir }
    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", inj_sf)
    assert_not status.success?
    assert_match(/Invalid TARGET_DB name in state file/, err)

    # 2. System database in state file
    sys_sf = File.join(backup_dir, ".restore_cutover_sys.state")
    File.write(sys_sf, <<~STATE)
      VERSION=1
      TARGET_DB=postgres
      STAGING_DB=postgres_staging_123
      ROLLBACK_DB=postgres_prerestore_123
      TARGET_STORAGE=/tmp/storage
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", sys_sf)
    assert_not status.success?
    assert_match(/Invalid TARGET_DB name in state file|prohibited system database/i, err)
  end

  test "rollback_cutover strictly rejects path traversal or prohibited root storage in state file" do
    backup_dir = File.join(@tmpdir, "rollback_path_vault")
    FileUtils.mkdir_p(backup_dir)

    # 1. Traversal in storage path
    trav_sf = File.join(backup_dir, ".restore_cutover_trav.state")
    File.write(trav_sf, <<~STATE)
      VERSION=1
      TARGET_DB=safe_db
      STAGING_DB=safe_db_staging_123
      ROLLBACK_DB=safe_db_prerestore_123
      TARGET_STORAGE=/var/data/../../etc
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    env = { "BACKUP_DIR" => backup_dir }
    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", trav_sf)
    assert_not status.success?
    assert_match(/Invalid TARGET_STORAGE path in state file/, err)

    # 2. Root system directory
    root_sf = File.join(backup_dir, ".restore_cutover_root.state")
    File.write(root_sf, <<~STATE)
      VERSION=1
      TARGET_DB=safe_db
      STAGING_DB=safe_db_staging_123
      ROLLBACK_DB=safe_db_prerestore_123
      TARGET_STORAGE=/etc
      STAGING_STORAGE=/tmp/storage_staging
      ROLLBACK_STORAGE=/tmp/storage_prerestore
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", root_sf)
    assert_not status.success?
    assert_match(/prohibited system directory/, err)
  end

  test "rollback_cutover refuses mass rollback without explicit target or all flag" do
    backup_dir = File.join(@tmpdir, "rollback_mass_vault")
    FileUtils.mkdir_p(backup_dir)

    # Create two state files
    sf_1 = File.join(backup_dir, ".restore_cutover_db1.state")
    sf_2 = File.join(backup_dir, ".restore_cutover_db2.state")
    [sf_1, sf_2].each_with_index do |sf, idx|
      File.write(sf, <<~STATE)
        VERSION=1
        TARGET_DB=db_#{idx}
        STAGING_DB=db_#{idx}_staging_100
        ROLLBACK_DB=db_#{idx}_prerestore_100
        TARGET_STORAGE=/tmp/storage_#{idx}
        STAGING_STORAGE=/tmp/storage_staging_#{idx}
        ROLLBACK_STORAGE=/tmp/storage_prerestore_#{idx}
        TARGET_DB_EXISTS=1
        TARGET_STORAGE_EXISTS=1
        STATE=STAGING
      STATE
    end

    env = { "BACKUP_DIR" => backup_dir }
    # 1. No arguments provided
    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover")
    assert_not status.success?
    assert_match(/Multiple or unconfirmed cutover state files exist/i, err)
    assert_match(/specify the target DB or state file/i, err)

    # 2. --all without --force
    out_all, err_all, status_all = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", "--all")
    assert_not status_all.success?
    assert_match(/rollback-cutover --all --force/i, err_all + out_all)
  end

  test "rollback_cutover status inspection mode is non-mutating" do
    backup_dir = File.join(@tmpdir, "rollback_status_vault")
    FileUtils.mkdir_p(backup_dir)

    sf = File.join(backup_dir, ".restore_cutover_inspect_db.state")
    content = <<~STATE
      VERSION=1
      TARGET_DB=inspect_db
      STAGING_DB=inspect_db_staging_100
      ROLLBACK_DB=inspect_db_prerestore_100
      TARGET_STORAGE=/tmp/storage_inspect
      STAGING_STORAGE=/tmp/staging_inspect
      ROLLBACK_STORAGE=/tmp/rollback_inspect
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGED_VALIDATED
    STATE
    File.write(sf, content)

    env = { "BACKUP_DIR" => backup_dir }
    out, _err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", "--status", sf)
    assert status.success?, "Status mode must succeed"
    assert_match(/\[Cutover Status Inspection\]/, out)
    assert_match(/Target Database:\s+inspect_db/, out)
    assert_match(/Recorded State:\s+STAGED_VALIDATED/, out)

    # Non-mutating invariant: state file still exists and unchanged
    assert File.exist?(sf)
    assert_equal content, File.read(sf)
  end

  test "concurrency lock blocks competing restore and rollback operations" do
    backup_dir = File.join(@tmpdir, "lock_vault")
    FileUtils.mkdir_p(backup_dir)
    target_db = "carty_lock_test_db"

    # Hold kernel flock lock on .lock file and create fallback .lock_d
    lock_file = File.join(backup_dir, ".restore_cutover_#{target_db}.lock")
    lock_f = File.open(lock_file, File::RDWR | File::CREAT, 0644)
    lock_f.flock(File::LOCK_EX)

    lock_dir = File.join(backup_dir, ".restore_cutover_#{target_db}.lock_d")
    FileUtils.mkdir_p(lock_dir)
    File.write(File.join(lock_dir, "pid"), Process.pid.to_s)

    dummy_db = File.join(@tmpdir, "dummy_db.sql.gz.enc")
    File.write(dummy_db, "encrypted_dummy_payload")

    env = {
      "BACKUP_DIR" => backup_dir,
      "TARGET_DB" => target_db,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    # Attempt restore
    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_db)
    assert_not status.success?
    assert_match(/Another restore or rollback operation is currently active for target '#{target_db}'/, err)

    # Create state file so rollback-cutover resolves target DB and attempts lock acquisition
    sf = File.join(backup_dir, ".restore_cutover_#{target_db}.state")
    File.write(sf, <<~STATE)
      VERSION=1
      TARGET_DB=#{target_db}
      STAGING_DB=#{target_db}_staging_100
      ROLLBACK_DB=#{target_db}_prerestore_100
      TARGET_STORAGE=/tmp/storage
      STAGING_STORAGE=/tmp/staging
      ROLLBACK_STORAGE=/tmp/rollback
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      STATE=STAGING
    STATE

    # Attempt rollback
    _out_rb, err_rb, status_rb = Open3.capture3(env, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert_not status_rb.success?
    assert_match(/Another restore or rollback operation is currently active for target '#{target_db}'/, err_rb)
  ensure
    lock_f&.close
    FileUtils.rm_rf(lock_file) if lock_file
    FileUtils.rm_rf(lock_dir) if lock_dir
    FileUtils.rm_rf(sf) if sf
  end

  test "restore enforces MAX_BACKUP_AGE_HOURS replay gate unless overridden" do
    db = active_test_db_config
    target_db = unique_database_name("carty_age_tgt")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key)

    # Decrypt manifest, alter timestamp to 10 hours ago, re-encrypt
    plain_manifest_path = File.join(@tmpdir, "modified_manifest.json")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "decrypt", backup[:manifest_enc], plain_manifest_path)
    manifest_data = JSON.parse(File.read(plain_manifest_path))
    manifest_data["created_at_utc"] = (Time.now.utc - (10 * 3600)).iso8601
    manifest_data["timestamp"] = (Time.now.utc - (10 * 3600)).strftime("%Y%m%d_%H%M%S")
    File.write(plain_manifest_path, JSON.pretty_generate(manifest_data))

    modified_manifest_enc = File.join(@tmpdir, "carty_manifest_stale.json.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", plain_manifest_path, modified_manifest_enc)

    target_storage = File.join(@tmpdir, "target_storage_age")
    FileUtils.mkdir_p(target_storage)

    env_blocked = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "MAX_BACKUP_AGE_HOURS" => "2",
    }

    _out, err, status = Open3.capture3(env_blocked, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], modified_manifest_enc)
    assert_not status.success?, "Restore must fail closed when backup exceeds MAX_BACKUP_AGE_HOURS"
    assert_match(/BACKUP REPLAY \/ AGE GATE FAILED/, err)
    assert_match(/exceeds MAX_BACKUP_AGE_HOURS=2h/, err)
    assert_match(/ALLOW_STALE_RESTORE=yes/, err)

    env_override = env_blocked.merge("ALLOW_STALE_RESTORE" => "yes")
    out_ov, err_ov, status_ov = Open3.capture3(env_override, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], modified_manifest_enc)
    assert status_ov.success?, "Restore with ALLOW_STALE_RESTORE=yes must bypass age gate: #{err_ov}"
    assert_match(/ALLOW_STALE_RESTORE=yes/, out_ov + err_ov)
  end

  test "database-only restore and cutover rollback works without storage archive" do
    db = active_test_db_config
    target_db = unique_database_name("carty_dbonly_tgt")
    test_key = SecureRandom.hex(32)

    # 1. Create target DB with pre-restore sentinel
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE pre_sentinel (msg text); INSERT INTO pre_sentinel VALUES ('original_data');")

    backup = create_test_backup_pair(db, test_key)

    # Isolate DB archive without a paired manifest so it runs in standalone DB mode
    solo_dir = File.join(@tmpdir, "solo_db_dir")
    FileUtils.mkdir_p(solo_dir)
    solo_db = File.join(solo_dir, "carty_backup_solo.sql.gz.enc")
    FileUtils.cp(backup[:db_enc], solo_db)

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => @tmpdir,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "ALLOW_UNVERIFIED_RESTORE" => "yes",
      "TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION" => "yes",
    }

    # Restore without storage archive and simulate interruption after DB promotion
    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", solo_db)
    assert_not status.success?, "Simulated interruption should exit non-zero"

    state_file = File.join(@tmpdir, ".restore_cutover_#{target_db}.state")
    assert File.exist?(state_file), "State file must exist at #{state_file}"
    state_content = File.read(state_file)
    assert_match(/TARGET_STORAGE=NONE/, state_content)
    assert_match(/TARGET_STORAGE_EXISTS=0/, state_content)

    # Rollback must successfully parse the state file and restore pre_sentinel
    env_rb = env_restore.except("TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION")
    rb_out, rb_err, rb_status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert rb_status.success?, "Rollback must succeed for database-only restore: #{rb_err}\n#{rb_out}"
    assert_not File.exist?(state_file), "State file must be removed after successful rollback"

    # Verify original target DB data is preserved
    out_q, _err_q, status_q = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT msg FROM pre_sentinel;")
    assert status_q.success?
    assert_equal "original_data", out_q.strip
  end

  test "backup acquires mutual exclusion concurrency lock on database" do
    db = active_test_db_config
    src_db = unique_database_name("carty_bklock")
    test_key = SecureRandom.hex(32)

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{src_db};")

    env_backup = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "DB_NAME" => src_db,
      "BACKUP_DIR" => File.join(@tmpdir, "backups"),
      "STORAGE_DIR" => File.join(@tmpdir, "empty_storage"),
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "BACKUP_OFFSITE_COMMAND" => "true",
    }

    # Manually hold lock on src_db using flock
    FileUtils.mkdir_p(File.join(@tmpdir, "backups"))
    lock_file = File.join(@tmpdir, "backups", ".restore_cutover_#{src_db}.lock")
    lock_f = File.open(lock_file, File::RDWR | File::CREAT, 0600)
    assert lock_f.flock(File::LOCK_EX | File::LOCK_NB), "Must acquire exclusive flock for test setup"

    # Attempt to run backup while lock is held
    _out, err, status = Open3.capture3(env_backup, "bash", BACKUP_SCRIPT, "backup")
    assert_not status.success?, "Backup must fail when database lock is held"
    assert_match(/Concurrency lock failed/, err)

    # Release lock and verify backup succeeds
    lock_f.flock(File::LOCK_UN)
    lock_f.close

    out_ok, err_ok, status_ok = Open3.capture3(env_backup, "bash", BACKUP_SCRIPT, "backup")
    assert status_ok.success?, "Backup must succeed when lock is available: #{err_ok}\n#{out_ok}"
  ensure
    lock_f&.close rescue nil
  end

  test "age gate fails closed on missing or future manifest timestamp when configured" do
    db = active_test_db_config
    target_db = unique_database_name("carty_age_gate")
    test_key = SecureRandom.hex(32)

    backup = create_test_backup_pair(db, test_key)

    # Manifest with missing timestamp
    plain_manifest_path = File.join(@tmpdir, "manifest_notime.json")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "decrypt", backup[:manifest_enc], plain_manifest_path)
    manifest_data = JSON.parse(File.read(plain_manifest_path))
    manifest_data.delete("created_at_utc")
    manifest_data.delete("timestamp")
    File.write(plain_manifest_path, JSON.pretty_generate(manifest_data))

    notime_manifest_enc = File.join(@tmpdir, "carty_manifest_notime.json.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", plain_manifest_path, notime_manifest_enc)

    target_storage = File.join(@tmpdir, "target_storage_notime")
    FileUtils.mkdir_p(target_storage)

    env_gate = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "MAX_BACKUP_AGE_HOURS" => "24",
    }

    _out, err, status = Open3.capture3(env_gate, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], notime_manifest_enc)
    assert_not status.success?, "Restore must fail closed on missing timestamp when MAX_BACKUP_AGE_HOURS is set"
    assert_match(/Manifest is missing created_at_utc\/timestamp/, err)

    # Manifest with future timestamp (+2 days)
    manifest_data["created_at_utc"] = (Time.now.utc + (48 * 3600)).iso8601
    manifest_data["timestamp"] = (Time.now.utc + (48 * 3600)).strftime("%Y%m%d_%H%M%S")
    File.write(plain_manifest_path, JSON.pretty_generate(manifest_data))
    future_manifest_enc = File.join(@tmpdir, "carty_manifest_future.json.enc")
    Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => test_key }, "ruby", CRYPTO_SCRIPT, "encrypt", plain_manifest_path, future_manifest_enc)

    _out_fut, err_fut, status_fut = Open3.capture3(env_gate, "bash", BACKUP_SCRIPT, "restore", backup[:db_enc], backup[:storage_enc], future_manifest_enc)
    assert_not status_fut.success?, "Restore must fail closed on future timestamp when MAX_BACKUP_AGE_HOURS is set"
    assert_match(/in the future/, err_fut)
  end

  test "retention policy preserves latest backup set and prunes stale temporary files" do
    b_dir = File.join(@tmpdir, "retention_test_dir")
    FileUtils.mkdir_p(b_dir)

    old_db = File.join(b_dir, "carty_backup_20261010_120000.sql.gz.enc")
    old_st = File.join(b_dir, "carty_storage_20261010_120000.tar.gz.enc")
    old_mf = File.join(b_dir, "carty_manifest_20261010_120000.json.enc")
    [old_db, old_st, old_mf].each { |f| File.write(f, "old_backup_data") }

    new_db = File.join(b_dir, "carty_backup_20261015_120000.sql.gz.enc")
    new_st = File.join(b_dir, "carty_storage_20261015_120000.tar.gz.enc")
    new_mf = File.join(b_dir, "carty_manifest_20261015_120000.json.enc")
    [new_db, new_st, new_mf].each { |f| File.write(f, "new_backup_data") }

    stale_tmp = File.join(b_dir, "tmp_restore_db_99999.sql.gz")
    File.write(stale_tmp, "stale_plaintext_dump")

    # Set mtime to 10 days ago (older than RETENTION_DAYS=5)
    past_time = 10.days.ago.to_time # File.utime takes a plain Time
    [old_db, old_st, old_mf, new_db, new_st, new_mf, stale_tmp].each do |f|
      File.utime(past_time, past_time, f)
    end

    # Run retention block directly in bash
    script = <<~BASH
      BACKUP_DIR="#{b_dir}"
      RETENTION_DAYS=5
      latest_db_archive="$(find "${BACKUP_DIR}" -maxdepth 1 -name "carty_backup_*.sql.gz.enc" 2>/dev/null | sort | tail -n 1 || true)"
      if [ -n "${latest_db_archive}" ]; then
        old_db_backups="$(find "${BACKUP_DIR}" -maxdepth 1 -name "carty_backup_*.sql.gz.enc" -mtime "+${RETENTION_DAYS}" 2>/dev/null || true)"
        for old_db in ${old_db_backups}; do
          if [ "${old_db}" = "${latest_db_archive}" ]; then
            continue
          fi
          old_ts="$(basename "${old_db}" | sed -E 's/carty_backup_([0-9]{8}_[0-9]{6})\.sql\.gz\.enc/\\1/')"
          rm -f "${old_db}"
          if [ -n "${old_ts}" ]; then
            rm -f "${BACKUP_DIR}/carty_storage_${old_ts}.tar.gz.enc"
            rm -f "${BACKUP_DIR}/carty_manifest_${old_ts}.json.enc"
          fi
        done
      fi
      find "${BACKUP_DIR}" -maxdepth 1 -name "tmp_restore_*" -mtime +1 -exec rm -f {} + 2>/dev/null || true
    BASH

    _out, err, status = Open3.capture3("bash", "-c", script)
    assert status.success?, "Retention script must execute cleanly: #{err}"

    # Newest backup set MUST be preserved even though it is older than 5 days
    assert File.exist?(new_db), "Latest DB archive must be preserved"
    assert File.exist?(new_st), "Latest Storage archive must be preserved"
    assert File.exist?(new_mf), "Latest Manifest archive must be preserved"

    # Older backup set must be pruned
    assert_not File.exist?(old_db), "Older DB archive must be pruned"
    assert_not File.exist?(old_st), "Older Storage archive must be pruned"
    assert_not File.exist?(old_mf), "Older Manifest archive must be pruned"

    # Stale temporary file must be pruned
    assert_not File.exist?(stale_tmp), "Stale temporary restore dump must be pruned"
  end

  test "manifest verify_decrypted raises on missing files instead of silent bypass" do
    require_relative "../../script/backup_manifest"
    manifest_file = File.join(@tmpdir, "dummy_manifest.json")
    manifest = {
      "version" => "1.0",
      "database" => { "plaintext_sha256" => Digest::SHA256.hexdigest("db") },
      "storage" => { "plaintext_sha256" => Digest::SHA256.hexdigest("storage") },
    }
    File.write(manifest_file, JSON.pretty_generate(manifest))

    nonexistent_db = File.join(@tmpdir, "missing_db.sql.gz")
    err = assert_raises(RuntimeError) do
      BackupManifest.verify_decrypted(manifest_file, nonexistent_db)
    end
    assert_match(/DECRYPTED DATABASE FILE NOT FOUND/, err.message)
  end

  test "crypto encrypt and decrypt clean up temporary files on unexpected failure" do
    key = SecureRandom.hex(32)
    nonexistent = File.join(@tmpdir, "ghost_file.bin")
    out_file = File.join(@tmpdir, "out.bin")

    _out, err, status = Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => key }, "ruby", CRYPTO_SCRIPT, "encrypt", nonexistent, out_file)
    assert_not status.success?, "Must fail when input file is missing: #{err}"

    # Confirm no .tmp_* files were left behind
    leftover_tmp = Dir.glob(File.join(@tmpdir, "out.bin.tmp_*"))
    assert_empty leftover_tmp, "No temporary files must be left behind on encryption failure"
  end

  # --- FIND-ADV-01: Backup and Storage Isolation Regression Tests ---

  test "path resolution follows a dangling symlink to where writes through it would land" do
    target = File.join(@tmpdir, "not_created_yet")
    link = File.join(@tmpdir, "dangling")
    File.symlink(target, link)
    FileUtils.mkdir_p(File.join(@tmpdir, "real"))
    File.symlink(File.join(@tmpdir, "real"), File.join(@tmpdir, "linked"))

    cmd = %(source "#{BACKUP_SCRIPT}" >/dev/null 2>&1; resolve_canonical_path "$1"; resolve_canonical_path "$2"; resolve_canonical_path "$3")
    out, _err, status = Open3.capture3({ "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32) }, "bash", "-c", cmd, "resolve",
                                       File.join(link, "file"), File.join(@tmpdir, "linked", "x", "..", "y"), File.join(@tmpdir, "nope", "a"))

    assert status.success?
    real_tmp = File.realpath(@tmpdir)
    assert_equal [File.join(real_tmp, "not_created_yet", "file"), File.join(real_tmp, "real", "y"), File.join(real_tmp, "nope", "a")],
                 out.lines.map(&:chomp)
  end

  test "FIND-ADV-01: default backup directory and storage directory are separated" do
    clean_env = {
      "STORAGE_DIR" => nil,
      "BACKUP_DIR" => nil,
      "DATABASE_URL" => "",
      "DB_HOST" => "127.0.0.1",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
    }
    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      echo "RESOLVED_STORAGE=${STORAGE_DIR}"
      echo "RESOLVED_BACKUP=${BACKUP_DIR}"
      if paths_overlap "${STORAGE_DIR}" "${BACKUP_DIR}"; then
        echo "OVERLAP=YES"
      else
        echo "OVERLAP=NO"
      fi
    )
    out, _err, status = Open3.capture3(clean_env, "bash", "-c", cmd)
    assert status.success?, "Script sourcing must succeed with clean environment"
    assert_match(/OVERLAP=NO/, out, "Default storage and backup directories must not overlap")
    storage_val = out[/RESOLVED_STORAGE=(.*)$/, 1]
    backup_val = out[/RESOLVED_BACKUP=(.*)$/, 1]
    assert_not_nil storage_val
    assert_not_nil backup_val
    assert_not_equal storage_val, backup_val
    assert_not storage_val.start_with?(backup_val + "/"), "Storage must not be nested in backup dir"
    assert_not backup_val.start_with?(storage_val + "/"), "Backup dir must not be nested in storage"
  end

  test "FIND-ADV-01: explicitly configured nested backup directory inside storage is rejected before destructive operations" do
    storage_dir = File.join(@tmpdir, "nested_hazard_storage")
    backup_dir = File.join(storage_dir, "backups")
    FileUtils.mkdir_p(backup_dir)

    env = {
      "STORAGE_DIR" => storage_dir,
      "BACKUP_DIR" => backup_dir,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "BACKUP_OFFSITE_COMMAND" => "true",
      "DATABASE_URL" => "",
    }

    _out_b, err_b, status_b = Open3.capture3(env, "bash", BACKUP_SCRIPT, "backup")
    assert_not status_b.success?, "Backup must reject nested backup directory"
    assert_match(/CRITICAL SAFETY GUARD: Storage directory '.*' and backup directory '.*' overlap!/, err_b)

    env_r = env.merge(
      "TARGET_DB" => "dummy_test_db",
      "TARGET_STORAGE_DIR" => storage_dir,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes"
    )
    _out_r, err_r, status_r = Open3.capture3(env_r, "bash", BACKUP_SCRIPT, "restore", "/tmp/fake.sql.gz.enc", "/tmp/fake.tar.gz.enc")
    assert_not status_r.success?, "Restore must reject nested backup directory"
    assert_match(/CRITICAL SAFETY GUARD: Storage directory '.*' and backup directory '.*' overlap!/, err_r)
  end

  test "FIND-ADV-01: inverted nesting where storage is nested inside backup directory is rejected" do
    backup_dir = File.join(@tmpdir, "vault_parent")
    storage_dir = File.join(backup_dir, "nested_storage")
    FileUtils.mkdir_p(storage_dir)

    env = {
      "STORAGE_DIR" => storage_dir,
      "BACKUP_DIR" => backup_dir,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "BACKUP_OFFSITE_COMMAND" => "true",
      "DATABASE_URL" => "",
    }

    _out, err, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "backup")
    assert_not status.success?, "Must reject inverted nested directories"
    assert_match(/CRITICAL SAFETY GUARD: Storage directory '.*' and backup directory '.*' overlap!/, err)
  end

  test "FIND-ADV-01: equivalent paths and symlink-based aliases cannot bypass overlap check" do
    real_storage = File.join(@tmpdir, "real_storage")
    FileUtils.mkdir_p(real_storage)
    symlink_storage = File.join(@tmpdir, "symlink_alias_storage")
    File.symlink(real_storage, symlink_storage)
    nested_backups = File.join(symlink_storage, "sub_backups")
    FileUtils.mkdir_p(nested_backups)

    env = {
      "STORAGE_DIR" => real_storage,
      "BACKUP_DIR" => nested_backups,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "BACKUP_OFFSITE_COMMAND" => "true",
      "DATABASE_URL" => "",
    }

    _out_sym, err_sym, status_sym = Open3.capture3(env, "bash", BACKUP_SCRIPT, "backup")
    assert_not status_sym.success?, "Symlink alias into storage directory must be caught by overlap detector"
    assert_match(/CRITICAL SAFETY GUARD: Storage directory '.*' and backup directory '.*' overlap!/, err_sym)

    dot_backups = File.join(real_storage, "dummy", "..", "direct_backups")
    FileUtils.mkdir_p(dot_backups)
    env_dot = env.merge("BACKUP_DIR" => dot_backups)
    _out_dot, err_dot, status_dot = Open3.capture3(env_dot, "bash", BACKUP_SCRIPT, "backup")
    assert_not status_dot.success?, "Dot-dot path alias into storage directory must be caught by overlap detector"
    assert_match(/CRITICAL SAFETY GUARD: Storage directory '.*' and backup directory '.*' overlap!/, err_dot)
  end

  test "FIND-ADV-01: full restore preserves all backup archives after successful cutover" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "safe_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "gen_item_preserve")

    # Place archives in backup_vault
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    # Add a sentinel older archive to the backup vault
    sentinel_archive = File.join(backup_vault, "carty_backup_sentinel_legacy.sql.gz.enc")
    File.write(sentinel_archive, "SENTINEL_ARCHIVE_DATA_IMMUTABLE")

    target_db = unique_database_name("carty_tgt")
    target_storage = File.join(@tmpdir, "safe_target_storage")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "old_file.txt"), "OLD_DATA")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert status.success?, "Full restore must succeed: #{err}\n#{out}"

    # Verify backup vault archives are 100% intact
    assert File.exist?(sentinel_archive), "Sentinel archive must be intact in backup vault"
    assert_equal "SENTINEL_ARCHIVE_DATA_IMMUTABLE", File.read(sentinel_archive)
    assert File.exist?(db_enc_dest), "Database archive must remain intact in backup vault"
    assert File.exist?(storage_enc_dest), "Storage archive must remain intact in backup vault"
    assert File.exist?(manifest_enc_dest), "Manifest archive must remain intact in backup vault"

    # Verify target storage has restored file and no internal temporary directories
    assert File.exist?(File.join(target_storage, pair[:storage_file]))
    assert_not File.exist?(File.join(target_storage, "old_file.txt"))
    assert_empty Dir.glob(File.join(target_storage, ".prerestore_*")), "No prerestore quarantine remnants"
    assert_empty Dir.glob(File.join(target_storage, ".staging_*")), "No staging remnants"
  end

  test "FIND-ADV-01: database-only restore preserves storage directory and all backup archives" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "db_only_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "db_only_item")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)

    sentinel_archive = File.join(backup_vault, "older_vault_backup.enc")
    File.write(sentinel_archive, "VAULT_PRESERVED")

    target_db = unique_database_name("carty_tgt")
    existing_storage = File.join(@tmpdir, "existing_untouched_storage")
    FileUtils.mkdir_p(File.join(existing_storage, "blobs"))
    sentinel_blob = File.join(existing_storage, "blobs", "canary.png")
    File.write(sentinel_blob, "ORIGINAL_CANARY_BLOB")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "ALLOW_UNVERIFIED_RESTORE" => "yes",
    }

    out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest)
    assert status.success?, "Database-only restore must succeed: #{err}\n#{out}"

    # Verify existing storage was not touched in any way
    assert File.exist?(sentinel_blob), "Existing storage blob must remain untouched"
    assert_equal "ORIGINAL_CANARY_BLOB", File.read(sentinel_blob)
    assert_empty Dir.glob(File.join(existing_storage, ".prerestore_*"))

    # Verify backup vault archives are intact
    assert File.exist?(sentinel_archive)
    assert File.exist?(db_enc_dest)
  end

  test "FIND-ADV-01: rollback preserves backup archives and restores original storage after interrupted restore" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "rb_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "rb_item")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    sentinel_archive = File.join(backup_vault, "must_not_delete.enc")
    File.write(sentinel_archive, "VAULT_PRESERVED_ON_ROLLBACK")

    target_db = unique_database_name("carty_tgt")
    target_storage = File.join(@tmpdir, "rb_target_storage")
    FileUtils.mkdir_p(target_storage)
    pre_restore_file = File.join(target_storage, "original_asset.txt")
    File.write(pre_restore_file, "ORIGINAL_ASSET_CONTENT")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_STORAGE_PROMOTION_FAILURE" => "yes",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?, "Restore with simulated promotion failure must exit non-zero"
    assert_match(/Failed to move staging storage directory/, err)

    # Original storage must be restored
    assert File.exist?(pre_restore_file), "Original asset in target storage must be reinstated by rollback"
    assert_equal "ORIGINAL_ASSET_CONTENT", File.read(pre_restore_file)

    # Backup vault archives must NEVER be deleted by rollback
    assert File.exist?(sentinel_archive), "Sentinel archive in backup vault must not be touched by rollback"
    assert_equal "VAULT_PRESERVED_ON_ROLLBACK", File.read(sentinel_archive)
    assert File.exist?(db_enc_dest), "Database archive must remain intact"
    assert File.exist?(storage_enc_dest), "Storage archive must remain intact"
    assert File.exist?(manifest_enc_dest), "Manifest archive must remain intact"
  end

  test "FIND-ADV-01: mountpoint cutover does not rename mountpoint directory and safely purges prerestore quarantine" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "mnt_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "mnt_item")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_tgt")
    target_storage = File.join(@tmpdir, "simulated_mountpoint_storage")
    FileUtils.mkdir_p(File.join(target_storage, "subfolder"))
    File.write(File.join(target_storage, "subfolder", "pre_file.txt"), "PRE_RESTORE_DATA")

    initial_ino = File.stat(target_storage).ino

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_FORCE_TARGET_STORAGE_IS_MOUNTPOINT" => "1",
    }

    out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert status.success?, "Mountpoint restore must succeed: #{err}\n#{out}"

    # Critical mountpoint invariant: inode must not change (directory was not renamed)
    final_ino = File.stat(target_storage).ino
    assert_equal initial_ino, final_ino, "Mountpoint directory must NEVER be renamed"

    # Restored storage contents must be present
    assert File.exist?(File.join(target_storage, pair[:storage_file]))
    assert_not File.exist?(File.join(target_storage, "subfolder", "pre_file.txt"))

    # Quarantine and staging directories inside mountpoint must be purged
    assert_empty Dir.glob(File.join(target_storage, ".prerestore_*"))
    assert_empty Dir.glob(File.join(target_storage, ".staging_*"))

    # Backup vault remains intact
    assert File.exist?(db_enc_dest)
  end

  test "FIND-ADV-01: mountpoint rollback restores original contents without renaming mountpoint directory" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "mnt_rb_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "mnt_rb_item")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_tgt")
    target_storage = File.join(@tmpdir, "simulated_mountpoint_rb_storage")
    FileUtils.mkdir_p(File.join(target_storage, "keep_folder"))
    File.write(File.join(target_storage, "keep_folder", "stay.txt"), "ORIGINAL_PRE_ROLLBACK_DATA")

    initial_ino = File.stat(target_storage).ino

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_FORCE_TARGET_STORAGE_IS_MOUNTPOINT" => "1",
      "TEST_SIMULATE_STORAGE_PROMOTION_FAILURE" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?, "Restore with promotion failure must exit non-zero"

    # Mountpoint directory inode must be unchanged
    final_ino = File.stat(target_storage).ino
    assert_equal initial_ino, final_ino, "Mountpoint directory must NEVER be renamed even on rollback"

    # Original files must be reinstated
    assert File.exist?(File.join(target_storage, "keep_folder", "stay.txt"))
    assert_equal "ORIGINAL_PRE_ROLLBACK_DATA", File.read(File.join(target_storage, "keep_folder", "stay.txt"))

    # Temporary staging and prerestore directories removed
    assert_empty Dir.glob(File.join(target_storage, ".prerestore_*"))
    assert_empty Dir.glob(File.join(target_storage, ".staging_*"))
  end

  test "FIND-ADV-01: real container storage mountpoint is recognized as a mountpoint and protected against rename" do
    skip "Test only applies inside Docker container with /rails/storage" unless File.directory?("/rails/storage")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      if is_mountpoint "/rails/storage"; then
        echo "IS_MOUNTPOINT=YES"
      else
        echo "IS_MOUNTPOINT=NO"
      fi
    )
    out, _err, status = Open3.capture3("bash", "-c", cmd)
    assert status.success?
    assert_match(/IS_MOUNTPOINT=YES/, out, "/rails/storage must be detected as a mountpoint")
  end

  # --- FIND-ADV-01: Partial Move Failure Handling Regression Tests ---

  test "FIND-ADV-01 partial move: quarantine failure stops loop, compensates, and preserves all items" do
    target_dir = File.join(@tmpdir, "q_fail_target")
    quarantine_dir = File.join(target_dir, ".prerestore_test_1")
    FileUtils.mkdir_p(target_dir)

    File.write(File.join(target_dir, "item1.txt"), "ITEM_ONE")
    File.write(File.join(target_dir, "item2_fail.txt"), "ITEM_TWO_FAIL")
    File.write(File.join(target_dir, "item3.txt"), "ITEM_THREE")
    File.write(File.join(target_dir, ".hidden_item.txt"), "ITEM_HIDDEN")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM="item2_fail.txt"
      export TEST_INJECT_STORAGE_MOVE_FAIL_OP="quarantine"
      quarantine_storage_dir "#{target_dir}" "#{quarantine_dir}" 1
    )
    _out, err, status = Open3.capture3("bash", "-c", cmd)
    assert_not status.success?, "Quarantine must fail when an item move fails"
    assert_match(/Quarantine aborted due to failure moving item 'item2_fail.txt'/, err)

    # All items must be preserved in target_dir with original contents
    assert File.exist?(File.join(target_dir, "item1.txt")), "item1 must be restored via compensation"
    assert_equal "ITEM_ONE", File.read(File.join(target_dir, "item1.txt"))
    assert File.exist?(File.join(target_dir, "item2_fail.txt")), "item2_fail must remain in target"
    assert_equal "ITEM_TWO_FAIL", File.read(File.join(target_dir, "item2_fail.txt"))
    assert File.exist?(File.join(target_dir, "item3.txt")), "item3 must remain in target"
    assert_equal "ITEM_THREE", File.read(File.join(target_dir, "item3.txt"))
    assert File.exist?(File.join(target_dir, ".hidden_item.txt")), ".hidden_item must remain in target"
    assert_equal "ITEM_HIDDEN", File.read(File.join(target_dir, ".hidden_item.txt"))

    # Quarantine directory must be cleanly removed after compensation
    assert_not File.exist?(quarantine_dir), "Quarantine dir must be removed after successful compensation"
  end

  test "FIND-ADV-01 partial move: promotion failure preserves staging directory and unmoved assets" do
    target_dir = File.join(@tmpdir, "p_fail_target")
    staging_dir = File.join(target_dir, ".staging_test_2")
    FileUtils.mkdir_p(staging_dir)

    File.write(File.join(staging_dir, "stage_a.bin"), "STAGE_A")
    File.write(File.join(staging_dir, "stage_fail.bin"), "STAGE_FAIL")
    File.write(File.join(staging_dir, "stage_c.bin"), "STAGE_C")
    File.write(File.join(staging_dir, ".stage_hidden.bin"), "STAGE_HIDDEN")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM="stage_fail.bin"
      export TEST_INJECT_STORAGE_MOVE_FAIL_OP="promote"
      promote_storage_dir "#{staging_dir}" "#{target_dir}" 1
    )
    _out, err, status = Open3.capture3("bash", "-c", cmd)
    assert_not status.success?, "Promotion must fail when an item move fails"
    assert_match(/Promotion aborted due to failure moving item 'stage_fail.bin'/, err)

    # Staging directory must NEVER be deleted by rm -rf on promotion failure
    assert File.directory?(staging_dir), "Staging directory must be preserved on promotion failure"
    assert File.exist?(File.join(staging_dir, "stage_a.bin")), "stage_a must be preserved (compensated)"
    assert_equal "STAGE_A", File.read(File.join(staging_dir, "stage_a.bin"))
    assert File.exist?(File.join(staging_dir, "stage_fail.bin")), "stage_fail must be preserved"
    assert_equal "STAGE_FAIL", File.read(File.join(staging_dir, "stage_fail.bin"))
    assert File.exist?(File.join(staging_dir, "stage_c.bin")), "stage_c must be preserved"
    assert_equal "STAGE_C", File.read(File.join(staging_dir, "stage_c.bin"))
    assert File.exist?(File.join(staging_dir, ".stage_hidden.bin")), ".stage_hidden must be preserved"
    assert_equal "STAGE_HIDDEN", File.read(File.join(staging_dir, ".stage_hidden.bin"))
  end

  test "FIND-ADV-01 partial move: reinstatement failure preserves quarantine directory and unmoved files" do
    target_dir = File.join(@tmpdir, "r_fail_target")
    quarantine_dir = File.join(target_dir, ".prerestore_test_3")
    FileUtils.mkdir_p(quarantine_dir)

    File.write(File.join(quarantine_dir, "orig_1.dat"), "ORIG_ONE")
    File.write(File.join(quarantine_dir, "orig_fail.dat"), "ORIG_TWO_FAIL")
    File.write(File.join(quarantine_dir, ".orig_hidden.dat"), "ORIG_HIDDEN")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM="orig_fail.dat"
      export TEST_INJECT_STORAGE_MOVE_FAIL_OP="reinstate"
      reinstate_quarantined_storage "#{target_dir}" "#{quarantine_dir}" 1 0
    )
    _out, err, status = Open3.capture3("bash", "-c", cmd)
    assert_not status.success?, "Reinstatement must fail when an item move fails"
    assert_match(/Failed to reinstate quarantined item 'orig_fail.dat'/, err)

    # Quarantine directory must NOT be removed by rm -rf on reinstatement failure
    assert File.directory?(quarantine_dir), "Quarantine directory must be preserved"
    assert File.exist?(File.join(quarantine_dir, "orig_fail.dat")), "orig_fail must stay in quarantine"
    assert_equal "ORIG_TWO_FAIL", File.read(File.join(quarantine_dir, "orig_fail.dat"))
    assert File.exist?(File.join(quarantine_dir, ".orig_hidden.dat")), ".orig_hidden must stay in quarantine"
    assert_equal "ORIG_HIDDEN", File.read(File.join(quarantine_dir, ".orig_hidden.dat"))

    # Already moved item must be in target
    assert File.exist?(File.join(target_dir, "orig_1.dat")), "orig_1 was already moved to target"
    assert_equal "ORIG_ONE", File.read(File.join(target_dir, "orig_1.dat"))
  end

  test "FIND-ADV-01 partial move: hidden directories and files are handled and preserved through failure" do
    target_dir = File.join(@tmpdir, "hidden_pres_target")
    quarantine_dir = File.join(target_dir, ".prerestore_test_4")
    FileUtils.mkdir_p(File.join(target_dir, ".tenant_meta"))
    File.write(File.join(target_dir, ".tenant_meta", "blob.info"), "META_INFO")
    File.write(File.join(target_dir, ".keep"), "KEEP")
    File.write(File.join(target_dir, "regular.txt"), "REGULAR")
    File.write(File.join(target_dir, "fail_me.txt"), "FAIL_ME")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM="fail_me.txt"
      export TEST_INJECT_STORAGE_MOVE_FAIL_OP="quarantine"
      quarantine_storage_dir "#{target_dir}" "#{quarantine_dir}" 1
    )
    _out, err, status = Open3.capture3("bash", "-c", cmd)
    assert_not status.success?
    assert_match(/Quarantine aborted due to failure moving item 'fail_me.txt'/, err)

    # All items including hidden directory must be preserved
    assert File.directory?(File.join(target_dir, ".tenant_meta"))
    assert_equal "META_INFO", File.read(File.join(target_dir, ".tenant_meta", "blob.info"))
    assert File.exist?(File.join(target_dir, ".keep"))
    assert File.exist?(File.join(target_dir, "regular.txt"))
    assert File.exist?(File.join(target_dir, "fail_me.txt"))
  end

  test "FIND-ADV-01 partial move: partial failure state can be safely retried and recovered" do
    target_dir = File.join(@tmpdir, "retry_target")
    quarantine_dir = File.join(target_dir, ".prerestore_retry")
    FileUtils.mkdir_p(quarantine_dir)

    File.write(File.join(quarantine_dir, "asset_1.txt"), "ASSET_ONE")
    File.write(File.join(quarantine_dir, "asset_2.txt"), "ASSET_TWO")

    # Step 1: Initial failure on asset_2.txt
    cmd_1 = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM="asset_2.txt"
      export TEST_INJECT_STORAGE_MOVE_FAIL_OP="reinstate"
      reinstate_quarantined_storage "#{target_dir}" "#{quarantine_dir}" 1 0
    )
    _out_1, err_1, status_1 = Open3.capture3("bash", "-c", cmd_1)
    assert_not status_1.success?
    assert_match(/Failed to reinstate quarantined item 'asset_2.txt'/, err_1)

    assert File.directory?(quarantine_dir), "Quarantine dir preserved after first failure"
    assert File.exist?(File.join(target_dir, "asset_1.txt"))
    assert File.exist?(File.join(quarantine_dir, "asset_2.txt"))

    # Step 2: Retry without failure injection
    cmd_2 = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      export TEST_INJECT_STORAGE_MOVE_FAIL_ITEM=""
      reinstate_quarantined_storage "#{target_dir}" "#{quarantine_dir}" 1 0
    )
    out_2, err_2, status_2 = Open3.capture3("bash", "-c", cmd_2)
    assert status_2.success?, "Retry must succeed cleanly: #{err_2}\n#{out_2}"

    assert File.exist?(File.join(target_dir, "asset_1.txt"))
    assert File.exist?(File.join(target_dir, "asset_2.txt"))
    assert_equal "ASSET_TWO", File.read(File.join(target_dir, "asset_2.txt"))
    assert_not File.exist?(quarantine_dir), "Quarantine dir must be purged only after verified complete reinstatement"
  end

  test "FIND-ADV-01 partial move: successful path verifies source is empty and cleanly purged" do
    target_dir = File.join(@tmpdir, "success_target")
    staging_dir = File.join(target_dir, ".staging_success")
    FileUtils.mkdir_p(staging_dir)

    File.write(File.join(staging_dir, "file_a.txt"), "CONTENT_A")
    File.write(File.join(staging_dir, ".hidden_b.txt"), "CONTENT_B")

    cmd = %(
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      promote_storage_dir "#{staging_dir}" "#{target_dir}" 1
    )
    out, err, status = Open3.capture3("bash", "-c", cmd)
    assert status.success?, "Normal promotion must succeed: #{err}\n#{out}"

    assert File.exist?(File.join(target_dir, "file_a.txt"))
    assert File.exist?(File.join(target_dir, ".hidden_b.txt"))
    assert_not File.exist?(staging_dir), "Staging dir must be purged on verified complete promotion"
  end

  test "FIND-ADV-01 partial move: caller integration prevents cutover commit and quarantine purge on partial move failure" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "caller_vault")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "caller_int_item")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_tgt")
    target_storage = File.join(@tmpdir, "caller_target_storage")
    FileUtils.mkdir_p(target_storage)
    original_asset = File.join(target_storage, "original_pre_restore.txt")
    File.write(original_asset, "PRE_RESTORE_MUST_SURVIVE")

    # The storage archive extracts root-level items (e.g. sample_file_*.txt)
    fail_item_name = pair[:storage_file]

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_FORCE_TARGET_STORAGE_IS_MOUNTPOINT" => "1",
      "TEST_INJECT_STORAGE_MOVE_FAIL_OP" => "promote",
      "TEST_INJECT_STORAGE_MOVE_FAIL_ITEM" => fail_item_name,
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?, "Restore must fail when promotion encounters partial move failure"
    assert_match(/Failed to move storage item|Promotion aborted/, err)

    # Original storage asset must be preserved and reinstated
    assert File.exist?(original_asset), "Original pre-restore asset must be reinstated on rollback"
    assert_equal "PRE_RESTORE_MUST_SURVIVE", File.read(original_asset)

    # State file must NOT be CUTOVER_COMMITTED
    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    if File.exist?(state_file)
      content = File.read(state_file)
      assert_not_match(/STATE=CUTOVER_COMMITTED/, content)
      assert_not_match(/STATE=PURGING_ROLLBACK/, content)
    end

    # Backup vault archives must remain 100% intact
    assert File.exist?(db_enc_dest), "DB archive must remain intact"
    assert File.exist?(storage_enc_dest), "Storage archive must remain intact"
    assert File.exist?(manifest_enc_dest), "Manifest archive must remain intact"
  end

  # --- FIND-ADV-02: Crash Recovery During PROMOTING_DB Regression Tests ---

  test "FIND-ADV-02: crash before rename with state PROMOTING_DB recovers original database and storage" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "vault_crash_before")
    FileUtils.mkdir_p(backup_vault)

    create_test_backup_pair(db, test_key, record_value: "restored_gen2")

    target_db = unique_database_name("carty_cbf")
    rollback_db = "#{target_db}_prerestore_1001"
    staging_db = "#{target_db}_staging_1001"

    target_storage = File.join(@tmpdir, "storage_target_cbf")
    rollback_storage = "#{target_storage}_prerestore_1001"
    FileUtils.mkdir_p(rollback_storage)
    File.write(File.join(rollback_storage, "orig_file.txt"), "ORIGINAL_STORAGE_PAYLOAD")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{staging_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE sentinel (val text); INSERT INTO sentinel VALUES ('ORIGINAL_DB_PAYLOAD');")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", staging_db, "-c", "CREATE TABLE sentinel (val text); INSERT INTO sentinel VALUES ('STAGING_DB_PAYLOAD');")

    rb_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{rollback_db}';")
    stg_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{staging_db}';")
    rb_oid = rb_oid_out.strip
    stg_oid = stg_oid_out.strip

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=#{target_storage}
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=#{stg_oid}
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{rb_oid}
      ROLLBACK_STORAGE=#{rollback_storage}
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1001
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status.success?, "Rollback must succeed: #{err}\n#{out}"

    # Target database must contain original payload
    val_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT val FROM sentinel;")
    assert_equal "ORIGINAL_DB_PAYLOAD", val_out.strip

    # Target storage must contain original file
    assert File.exist?(File.join(target_storage, "orig_file.txt"))
    assert_equal "ORIGINAL_STORAGE_PAYLOAD", File.read(File.join(target_storage, "orig_file.txt"))

    # State file must be cleaned up
    assert_not File.exist?(state_file)
  end

  test "FIND-ADV-02: crash immediately after rename during PROMOTING_DB restores original database and storage" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "vault_crash_after_rename")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "restored_payload_v2", storage_content: "RESTORED_STORAGE_V2")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_crsh")
    target_storage = File.join(@tmpdir, "storage_crash_after_rename")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "original_asset.txt"), "ORIGINAL_STORAGE_V1")

    # Create target database with pre-restore generation sentinel
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE sentinel_records (value text); INSERT INTO sentinel_records VALUES ('original_generation_v1');"
    )

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_CRASH_DURING_PROMOTING_DB" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?, "Process must crash (kill -9) immediately after rename during PROMOTING_DB"

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    assert File.exist?(state_file), "Durable state file must exist"
    state_content = File.read(state_file)
    assert_match(/STATE=PROMOTING_DB/, state_content, "State file must still be PROMOTING_DB at time of crash")
    assert_match(/VERSION=1.1/, state_content)

    # In PostgreSQL, target_db currently has the restored generation because ALTER DATABASE rename succeeded before crash!
    val_cur, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT name FROM items;")
    assert_equal "restored_payload_v2", val_cur.strip, "Post-crash catalog target_db currently contains restored generation"

    # Now run rollback-cutover
    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }
    out_rb, err_rb, status_rb = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status_rb.success?, "Rollback must succeed: #{err_rb}\n#{out_rb}"

    # Target database must be reversed back to original generation v1
    val_after, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM sentinel_records;")
    assert_equal "original_generation_v1", val_after.strip, "Target database must be safely rolled back to original generation v1"

    # Target storage must contain original asset
    assert File.exist?(File.join(target_storage, "original_asset.txt"))
    assert_equal "ORIGINAL_STORAGE_V1", File.read(File.join(target_storage, "original_asset.txt"))

    # State file must be cleaned up
    assert_not File.exist?(state_file)
  end

  test "FIND-ADV-02: crash after DB_PROMOTED does not perform incorrect second reversal" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "vault_crash_after_db_promoted")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "restored_payload_v3")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_crsh3")
    target_storage = File.join(@tmpdir, "storage_crash_after_db_promoted")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "original_asset.txt"), "ORIGINAL_STORAGE_V3")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3(
      { "PGPASSWORD" => db[:password] },
      "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db,
      "-c", "CREATE TABLE sentinel_records (value text); INSERT INTO sentinel_records VALUES ('original_generation_v3');"
    )

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_SIMULATE_CRASH_AFTER_DB_PROMOTION" => "yes",
    }

    _out, _err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    assert File.exist?(state_file)
    assert_match(/STATE=DB_PROMOTED/, File.read(state_file))

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }
    out_rb, err_rb, status_rb = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status_rb.success?, "Rollback must succeed: #{err_rb}\n#{out_rb}"

    val_after, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT value FROM sentinel_records;")
    assert_equal "original_generation_v3", val_after.strip
    assert File.exist?(File.join(target_storage, "original_asset.txt"))
  end

  test "FIND-ADV-02: repeated recovery running rollback-cutover again is safe and idempotent" do
    db = active_test_db_config
    target_db = unique_database_name("carty_idemp")
    rollback_db = "#{target_db}_prerestore_1004"
    staging_db = "#{target_db}_staging_1004"
    backup_vault = File.join(@tmpdir, "vault_idemp")
    FileUtils.mkdir_p(backup_vault)

    # Set up: target_db already has original data (already recovered)
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE sentinel (val text); INSERT INTO sentinel VALUES ('RECOVERED_STABLE');")
    tgt_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{target_db}';")
    tgt_oid = tgt_oid_out.strip

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=NONE
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=999999
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{tgt_oid}
      ROLLBACK_STORAGE=NONE
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=0
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1004
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status.success?, "Repeated rollback must succeed idempotently: #{err}\n#{out}"

    val_after, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT val FROM sentinel;")
    assert_equal "RECOVERED_STABLE", val_after.strip, "Already-recovered database must remain untouched"
    assert_not File.exist?(state_file)
  end

  test "FIND-ADV-02: unexpected target database OID halts safely without deleting or modifying databases" do
    db = active_test_db_config
    target_db = unique_database_name("carty_alien")
    rollback_db = "#{target_db}_prerestore_1005"
    staging_db = "#{target_db}_staging_1005"
    backup_vault = File.join(@tmpdir, "vault_alien")
    FileUtils.mkdir_p(backup_vault)

    # Create target_db (alien OID) and rollback_db
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE sentinel (val text); INSERT INTO sentinel VALUES ('ALIEN_PAYLOAD');")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE sentinel (val text); INSERT INTO sentinel VALUES ('ORIGINAL_PAYLOAD');")

    rb_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{rollback_db}';")
    rb_oid = rb_oid_out.strip

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=NONE
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=555555
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{rb_oid}
      ROLLBACK_STORAGE=NONE
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=0
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1005
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    _out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert_not status.success?, "Rollback must refuse to run when target database OID is alien"
    assert_match(/Target database '.*' exists with unexpected OID/, err)

    # Alien target database and rollback database must NOT be dropped or overwritten
    alien_val, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT val FROM sentinel;")
    assert_equal "ALIEN_PAYLOAD", alien_val.strip
    rb_val, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-t", "-A", "-c", "SELECT val FROM sentinel;")
    assert_equal "ORIGINAL_PAYLOAD", rb_val.strip

    # State file must be preserved
    assert File.exist?(state_file)
  end

  test "FIND-ADV-02: database identity verification ensures recovered target contains expected original generation" do
    db = active_test_db_config
    target_db = unique_database_name("carty_ident")
    rollback_db = "#{target_db}_prerestore_1006"
    staging_db = "#{target_db}_staging_1006"
    backup_vault = File.join(@tmpdir, "vault_ident")
    FileUtils.mkdir_p(backup_vault)

    # Staging was promoted to target_db before crash
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE sentinel_audit (gen text); INSERT INTO sentinel_audit VALUES ('restored_v2_generation');")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE sentinel_audit (gen text); INSERT INTO sentinel_audit VALUES ('original_v1_generation');")

    tgt_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{target_db}';")
    rb_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{rollback_db}';")
    stg_promoted_oid = tgt_oid_out.strip
    expected_rb_oid = rb_oid_out.strip

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=NONE
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=#{stg_promoted_oid}
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{expected_rb_oid}
      ROLLBACK_STORAGE=NONE
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=0
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1006
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status.success?, "Rollback must succeed: #{err}\n#{out}"

    # Verify recovered target OID and data
    final_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{target_db}';")
    assert_equal expected_rb_oid, final_oid_out.strip, "Recovered target DB must have exact original rollback OID"

    gen_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT gen FROM sentinel_audit;")
    assert_equal "original_v1_generation", gen_out.strip, "Recovered target DB must contain original generation record"
  end

  test "FIND-ADV-02: recovered database and storage correspond to the exact same generation" do
    db = active_test_db_config
    target_db = unique_database_name("carty_stgcon")
    rollback_db = "#{target_db}_prerestore_1007"
    staging_db = "#{target_db}_staging_1007"
    backup_vault = File.join(@tmpdir, "vault_stgcon")
    FileUtils.mkdir_p(backup_vault)

    target_storage = File.join(@tmpdir, "storage_gen_match")
    rollback_storage = "#{target_storage}_prerestore_1007"
    FileUtils.mkdir_p(rollback_storage)
    File.write(File.join(rollback_storage, "gen1_blob.bin"), "GEN_1_BLOB")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE blobs (key text, gen text); INSERT INTO blobs VALUES ('gen2_blob.bin', 'gen2');")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE blobs (key text, gen text); INSERT INTO blobs VALUES ('gen1_blob.bin', 'gen1');")

    tgt_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{target_db}';")
    rb_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{rollback_db}';")

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=#{target_storage}
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=#{tgt_oid_out.strip}
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{rb_oid_out.strip}
      ROLLBACK_STORAGE=#{rollback_storage}
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1007
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status.success?, "Rollback must succeed: #{err}\n#{out}"

    # Database has gen1 blob record
    blob_key, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT key FROM blobs;")
    assert_equal "gen1_blob.bin", blob_key.strip

    # Storage has gen1 blob file
    assert File.exist?(File.join(target_storage, "gen1_blob.bin")), "Target storage must contain matching gen1 file"
    assert_equal "GEN_1_BLOB", File.read(File.join(target_storage, "gen1_blob.bin"))
    assert_not File.exist?(File.join(target_storage, "gen2_blob.bin")), "Target storage must never contain mismatched gen2 file"
  end

  test "FIND-ADV-02: state persistence failure after database rename reconciles from catalog without data loss" do
    db = active_test_db_config
    test_key = SecureRandom.hex(32)
    backup_vault = File.join(@tmpdir, "vault_state_fail")
    FileUtils.mkdir_p(backup_vault)

    pair = create_test_backup_pair(db, test_key, record_value: "restored_st_fail")
    db_enc_dest = File.join(backup_vault, File.basename(pair[:db_enc]))
    storage_enc_dest = File.join(backup_vault, File.basename(pair[:storage_enc]))
    manifest_enc_dest = File.join(backup_vault, File.basename(pair[:manifest_enc]))
    FileUtils.mv(pair[:db_enc], db_enc_dest)
    FileUtils.mv(pair[:storage_enc], storage_enc_dest)
    FileUtils.mv(pair[:manifest_enc], manifest_enc_dest)

    target_db = unique_database_name("carty_stf")
    target_storage = File.join(@tmpdir, "storage_stf")
    FileUtils.mkdir_p(target_storage)
    File.write(File.join(target_storage, "pre_storage.txt"), "PRE_STORAGE_STF")

    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE pre_data (txt text); INSERT INTO pre_data VALUES ('PRE_DB_STF');")

    env_restore = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
      "BACKUP_ENCRYPTION_KEY" => test_key,
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
      "TEST_INJECT_STATE_WRITE_FAIL_PHASE" => "DB_PROMOTED",
    }

    _out, err, status = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_dest, storage_enc_dest, manifest_enc_dest)
    assert_not status.success?, "Restore must fail when DB_PROMOTED state persistence fails"
    assert_match(/Failed to persist DB_PROMOTED cutover state/, err)

    # Automatic rollback during cleanup_restore_tmp must safely restore original target DB and storage
    val_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT txt FROM pre_data;")
    assert_equal "PRE_DB_STF", val_out.strip, "Original pre-restore database record must be preserved"
    assert File.exist?(File.join(target_storage, "pre_storage.txt")), "Original storage must be preserved"
  end

  test "FIND-ADV-02: recovery failure preserves rollback database and quarantine storage without purging" do
    db = active_test_db_config
    target_db = unique_database_name("carty_pres")
    rollback_db = "#{target_db}_prerestore_1009"
    staging_db = "#{target_db}_staging_1009"
    backup_vault = File.join(@tmpdir, "vault_pres")
    FileUtils.mkdir_p(backup_vault)

    target_storage = File.join(@tmpdir, "storage_pres")
    rollback_storage = "#{target_storage}_prerestore_1009"
    FileUtils.mkdir_p(rollback_storage)
    File.write(File.join(rollback_storage, "valuable_pre_asset.dat"), "CRITICAL_TENANT_ASSET")

    # Set up catalog with contradictory state: target_db has unexpected alien OID
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE pre_data (val text); INSERT INTO pre_data VALUES ('SURVIVING_PRE_DATA');")

    rb_oid_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT oid FROM pg_database WHERE datname='#{rollback_db}';")

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.1
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=#{target_storage}
      STAGING_DB=#{staging_db}
      STAGING_DB_OID=777777
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_DB_OID=#{rb_oid_out.strip}
      ROLLBACK_STORAGE=#{rollback_storage}
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1009
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    _out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert_not status.success?, "Rollback must fail closed when catalog has unexpected OID"
    assert_match(/unexpected OID/, err)

    # Rollback database and quarantine storage must NOT be purged
    rb_check, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-t", "-A", "-c", "SELECT val FROM pre_data;")
    assert_equal "SURVIVING_PRE_DATA", rb_check.strip, "Rollback database must be completely preserved"
    assert File.directory?(rollback_storage), "Quarantine storage directory must be preserved"
    assert File.exist?(File.join(rollback_storage, "valuable_pre_asset.dat")), "Quarantine storage asset must be preserved"

    # State file must be preserved
    assert File.exist?(state_file), "State file must be preserved for manual investigation"
  end

  test "FIND-ADV-02: backward compatibility with legacy VERSION 1.0 state files without OIDs" do
    db = active_test_db_config
    target_db = unique_database_name("carty_leg")
    rollback_db = "#{target_db}_prerestore_1010"
    staging_db = "#{target_db}_staging_1010"
    backup_vault = File.join(@tmpdir, "vault_leg")
    FileUtils.mkdir_p(backup_vault)

    target_storage = File.join(@tmpdir, "storage_leg")
    rollback_storage = "#{target_storage}_prerestore_1010"
    FileUtils.mkdir_p(rollback_storage)
    File.write(File.join(rollback_storage, "legacy_asset.txt"), "LEGACY_STORAGE_PAYLOAD")

    # Catalog state: promotion happened before crash (target_db exists with restored data, rollback_db has original data, staging_db absent)
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{rollback_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE sentinel (v text); INSERT INTO sentinel VALUES ('RESTORED_PAYLOAD');")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", rollback_db, "-c", "CREATE TABLE sentinel (v text); INSERT INTO sentinel VALUES ('ORIGINAL_LEGACY_PAYLOAD');")

    state_file = File.join(backup_vault, ".restore_cutover_#{target_db}.state")
    File.write(state_file, <<~EOF)
      VERSION=1.0
      STATE=PROMOTING_DB
      TARGET_DB=#{target_db}
      TARGET_STORAGE=#{target_storage}
      STAGING_DB=#{staging_db}
      STAGING_STORAGE=NONE
      ROLLBACK_DB=#{rollback_db}
      ROLLBACK_STORAGE=#{rollback_storage}
      TARGET_DB_EXISTS=1
      TARGET_STORAGE_EXISTS=1
      TARGET_STORAGE_IS_MOUNTPOINT=0
      TIMESTAMP=2026-10-26T00:00:00Z
      PID=1010
    EOF

    env_rb = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_DIR" => backup_vault,
    }

    out, err, status = Open3.capture3(env_rb, "bash", BACKUP_SCRIPT, "rollback-cutover", target_db)
    assert status.success?, "Rollback must handle VERSION=1.0: #{err}\n#{out}"

    # Target DB must be rolled back to original legacy payload
    v_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT v FROM sentinel;")
    assert_equal "ORIGINAL_LEGACY_PAYLOAD", v_out.strip

    # Target storage must be reinstated
    assert File.exist?(File.join(target_storage, "legacy_asset.txt"))
    assert_equal "LEGACY_STORAGE_PAYLOAD", File.read(File.join(target_storage, "legacy_asset.txt"))

    # State file must be cleaned up
    assert_not File.exist?(state_file)
  end

  # --- FIND-ADV-03: Validate Manually Supplied Archive Paths ---

  test "FIND-ADV-03: database archive inside TARGET_STORAGE_DIR is strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(File.join(target_storage, "nested"))

    db_archive = File.join(target_storage, "nested", "compromised_db.sql.gz.enc")
    storage_archive = File.join(vault, "valid_storage.tar.gz.enc")
    File.write(db_archive, "fake_db_encrypted")
    File.write(storage_archive, "fake_storage_encrypted")

    sentinel_file = File.join(target_storage, "sentinel.txt")
    File.write(sentinel_file, "PRESERVE_STORAGE_CONTENT")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", db_archive, storage_archive)
    assert_not status.success?, "Restore must fail when database archive resides inside TARGET_STORAGE_DIR"
    assert_match(/Database encrypted archive path '.*' overlaps TARGET_STORAGE_DIR/, stderr)
    assert_match(/Refusing restore because storage quarantine or promotion would destroy the source archive/, stderr)

    # Absence of destructive side effects
    assert File.exist?(sentinel_file), "Existing storage files must remain untouched"
    assert_equal "PRESERVE_STORAGE_CONTENT", File.read(sentinel_file)
    assert File.exist?(db_archive), "Source archive must not be deleted or quarantined"
    assert_empty Dir.glob(File.join(vault, ".restore_cutover_*")), "No lock or state files should be created"
  end

  test "FIND-ADV-03: storage archive inside TARGET_STORAGE_DIR is strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)

    db_archive = File.join(vault, "valid_db.sql.gz.enc")
    storage_archive = File.join(target_storage, "storage_inside_target.tar.gz.enc")
    File.write(db_archive, "fake_db_encrypted")
    File.write(storage_archive, "fake_storage_encrypted")

    asset_file = File.join(target_storage, "customer_doc.pdf")
    File.write(asset_file, "DOCUMENT_PAYLOAD")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", db_archive, storage_archive)
    assert_not status.success?, "Restore must fail when storage archive resides inside TARGET_STORAGE_DIR"
    assert_match(/Storage encrypted archive path '.*' overlaps TARGET_STORAGE_DIR/, stderr)

    # Absence of destructive side effects
    assert File.exist?(asset_file), "Existing customer document must remain intact"
    assert_equal "DOCUMENT_PAYLOAD", File.read(asset_file)
    assert File.exist?(storage_archive), "Source storage archive must remain intact"
    assert_empty Dir.glob(File.join(vault, ".restore_cutover_*")), "No lock or state files should be created"
  end

  test "FIND-ADV-03: archive path resolving inside storage through a symlink is strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    symlink_dir = File.join(@tmpdir, "external_symlinks")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)
    FileUtils.mkdir_p(symlink_dir)

    real_archive = File.join(target_storage, "real_db_archive.sql.gz.enc")
    File.write(real_archive, "fake_db_content")

    symlinked_archive = File.join(symlink_dir, "deceptive_link.sql.gz.enc")
    File.symlink(real_archive, symlinked_archive)

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", symlinked_archive)
    assert_not status.success?, "Restore must fail when symlinked archive target resides inside TARGET_STORAGE_DIR"
    assert_match(/overlaps TARGET_STORAGE_DIR/, stderr)

    # Absence of destructive side effects
    assert File.exist?(real_archive), "Real archive must remain intact in storage"
    assert File.symlink?(symlinked_archive), "Symlink must remain intact"
    assert_empty Dir.glob(File.join(vault, ".restore_cutover_*")), "No lock or state files should be created"
  end

  test "FIND-ADV-03: paths containing dotdot relative segments resolving inside storage are strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    outside_dir = File.join(@tmpdir, "outside_folder")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(File.join(target_storage, "subfolder"))
    FileUtils.mkdir_p(outside_dir)

    real_archive = File.join(target_storage, "subfolder", "actual_archive.sql.gz.enc")
    File.write(real_archive, "fake_db_content")

    # Path navigating out and back into storage: outside_folder/../target_storage/subfolder/../subfolder/actual_archive.sql.gz.enc
    dotdot_path = File.join(outside_dir, "..", "target_storage", "subfolder", "..", "subfolder", "actual_archive.sql.gz.enc")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dotdot_path)
    assert_not status.success?, "Restore must resolve '..' and reject archive paths inside TARGET_STORAGE_DIR"
    assert_match(/overlaps TARGET_STORAGE_DIR/, stderr)
    assert File.exist?(real_archive), "Target archive must remain untouched"
    assert_empty Dir.glob(File.join(vault, ".restore_cutover_*")), "No lock or state files should be created"
  end

  test "FIND-ADV-03: archive parent and child overlap cases are strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)

    # Case A: Archive resides in parent directory of storage when target_storage is a child
    parent_archive = File.join(target_storage, "parent_archive.sql.gz.enc")
    File.write(parent_archive, "fake_archive_payload")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", parent_archive)
    assert_not status.success?, "Archive overlapping storage parent/child hierarchy must be rejected"
    assert_match(/overlaps TARGET_STORAGE_DIR/, stderr)

    # Case B: Archive path overlaps quarantine/staging sibling paths
    staging_like_archive = "#{target_storage}_staging_12345"
    FileUtils.mkdir_p(File.dirname(staging_like_archive))
    File.write(staging_like_archive, "fake_staging_content")

    _out, stderr_2, status_2 = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", staging_like_archive)
    assert_not status_2.success?, "Archive overlapping staging storage path must be rejected"
    assert_match(/overlaps quarantine or staging storage path/, stderr_2)

    # Case C: Archive path overlaps BACKUP_DIR state file
    state_like_archive = File.join(vault, ".restore_cutover_test.state")
    File.write(state_like_archive, "fake_state")

    _out, stderr_3, status_3 = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", state_like_archive)
    assert_not status_3.success?, "Archive overlapping protected cutover state path must be rejected"
    assert_match(/overlaps protected state, lock, or temporary restore paths/, stderr_3)
  end

  test "FIND-ADV-03: missing files, directories instead of files, and prohibited file types are strictly rejected" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    # Case A: Missing file
    missing_file = File.join(vault, "nonexistent.sql.gz.enc")
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", missing_file)
    assert_not status.success?, "Missing archive file must fail closed"
    assert_match(/not found: #{Regexp.escape(missing_file)}/, stderr)

    # Case B: Directory instead of file
    dir_archive = File.join(vault, "fake_archive_dir.sql.gz.enc")
    FileUtils.mkdir_p(dir_archive)
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dir_archive)
    assert_not status.success?, "Directory supplied as archive must fail closed"
    assert_match(/path is a directory, not a regular file/, stderr)

    # Case C: Named pipe (FIFO)
    fifo_archive = File.join(vault, "named_pipe.sql.gz.enc")
    system("mkfifo", fifo_archive)
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", fifo_archive)
    assert_not status.success?, "FIFO special file must fail closed"
    assert_match(/special file prohibited/, stderr)

    # Case D: Device file (/dev/null)
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", "/dev/null")
    assert_not status.success?, "Device special file must fail closed"
    assert_match(/special file prohibited/, stderr)
  end

  test "FIND-ADV-03: valid archives in separate BACKUP_DIR are accepted by path validation" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    symlink_vault = File.join(@tmpdir, "symlink_vault")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)
    FileUtils.mkdir_p(symlink_vault)

    valid_db = File.join(vault, "valid_archive.sql.gz.enc")
    valid_storage = File.join(vault, "valid_storage.tar.gz.enc")
    valid_manifest = File.join(vault, "carty_manifest_20261026_000000.json.enc")
    File.write(valid_db, "valid_db_bytes")
    File.write(valid_storage, "valid_storage_bytes")
    File.write(valid_manifest, "valid_manifest_bytes")

    valid_symlink = File.join(symlink_vault, "symlink_to_valid.sql.gz.enc")
    File.symlink(valid_db, valid_symlink)

    bash_test = <<~BASH
      source "#{BACKUP_SCRIPT}"
      BACKUP_DIR="#{vault}"
      validate_archive_input "#{valid_db}" "Database" "mandatory" "#{target_storage}" || exit 10
      validate_archive_input "#{valid_storage}" "Storage" "mandatory" "#{target_storage}" || exit 11
      validate_archive_input "#{valid_manifest}" "Manifest" "mandatory" "#{target_storage}" || exit 12
      validate_archive_input "#{valid_symlink}" "Symlink DB" "mandatory" "#{target_storage}" || exit 13
      echo "ALL_INPUT_VALIDATIONS_PASSED"
    BASH

    out, err, status = Open3.capture3("bash", "-c", bash_test)
    assert status.success?, "Valid archives outside storage tree must pass validation: #{err}\n#{out}"
    assert_includes out, "ALL_INPUT_VALIDATIONS_PASSED"
  end

  test "FIND-ADV-03: rejection occurs before any database rename, storage quarantine, or destructive cleanup" do
    db = active_test_db_config
    target_db = unique_database_name("carty_preshield")
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)

    # Establish target database with sentinel table and row
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "CREATE DATABASE #{target_db};")
    Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-c", "CREATE TABLE sentinel (v text); INSERT INTO sentinel VALUES ('CRITICAL_PREEXISTING_RECORD');")

    # Establish storage asset
    sentinel_asset = File.join(target_storage, "preexisting_asset.txt")
    File.write(sentinel_asset, "CRITICAL_STORAGE_PAYLOAD")

    # Create invalid archive inside target_storage
    bad_archive = File.join(target_storage, "bad_archive.sql.gz.enc")
    File.write(bad_archive, "fake_encrypted_content")

    env = {
      "DB_HOST" => db[:host],
      "DB_PORT" => db[:port],
      "DB_USER" => db[:user],
      "DB_PASSWORD" => db[:password],
      "DATABASE_URL" => "",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => target_db,
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", bad_archive)
    assert_not status.success?, "Restore must fail immediately during path validation"
    assert_match(/overlaps TARGET_STORAGE_DIR/, stderr)

    # Assert ZERO destructive database side effects: target DB was not touched, renamed, or dropped
    v_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT v FROM sentinel;")
    assert_equal "CRITICAL_PREEXISTING_RECORD", v_out.strip, "Target database must remain completely unmodified"

    # Assert ZERO destructive filesystem side effects: storage was not quarantined or moved
    assert File.exist?(sentinel_asset), "Target storage assets must not be quarantined or moved"
    assert_equal "CRITICAL_STORAGE_PAYLOAD", File.read(sentinel_asset)

    # Assert no staging databases or quarantine databases exist in PostgreSQL
    cat_out, _, _ = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-t", "-A", "-c", "SELECT datname FROM pg_database WHERE datname LIKE '#{target_db}_%';")
    assert_empty cat_out.strip, "No staging or prerestore databases should be created in catalog"

    # Assert no staging directories or quarantine directories exist on disk
    quarantine_dirs = Dir.glob("#{target_storage}*").reject { |p| p == target_storage }
    assert_empty quarantine_dirs, "No staging or prerestore storage directories should be created"

    # Assert no lock or state files were created
    assert_empty Dir.glob(File.join(vault, ".restore_cutover_*")), "No lock or state files should be left in BACKUP_DIR"
  end

  test "FIND-ADV-03: all restore entry points apply the same archive path validation" do
    vault = File.join(@tmpdir, "vault")
    target_storage = File.join(@tmpdir, "target_storage")
    FileUtils.mkdir_p(vault)
    FileUtils.mkdir_p(target_storage)

    # Entry point 1: standard restore with explicit manifest inside storage
    valid_db = File.join(vault, "valid_db.sql.gz.enc")
    manifest_in_storage = File.join(target_storage, "manifest.json.enc")
    File.write(valid_db, "valid_db_bytes")
    File.write(manifest_in_storage, "fake_manifest")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "test_adv03_db",
      "TARGET_STORAGE_DIR" => target_storage,
      "BACKUP_DIR" => vault,
      "CONFIRM_DESTRUCTIVE_RESTORE" => "yes",
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", valid_db, "", manifest_in_storage)
    assert_not status.success?, "Explicit manifest inside storage must be rejected"
    assert_match(/Manifest encrypted archive path '.*' overlaps TARGET_STORAGE_DIR/, stderr)

    # Entry point 2: standard restore with discovered manifest inside storage
    db_in_storage = File.join(target_storage, "carty_backup_20261026_120000.sql.gz.enc")
    disc_manifest = File.join(target_storage, "carty_manifest_20261026_120000.json.enc")
    File.write(db_in_storage, "fake_db")
    File.write(disc_manifest, "fake_manifest")

    _out, stderr_2, status_2 = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", db_in_storage)
    assert_not status_2.success?, "Restore with discovered manifest in storage must be rejected at input validation"
    assert_match(/overlaps TARGET_STORAGE_DIR/, stderr_2)

    # Entry point 3: download command to storage directory
    _out, stderr_3, status_3 = Open3.capture3(env, "bash", BACKUP_SCRIPT, "download", "latest", target_storage)
    assert_not status_3.success?, "Download destination overlapping storage directory must be rejected"
    assert_match(/Destination directory '.*' overlaps storage directory/, stderr_3)
  end

  def with_env(new_env)
    old_env = {}
    new_env.each do |k, v|
      old_env[k] = ENV[k]
      ENV[k] = v
    end
    yield
  ensure
    old_env.each do |k, v|
      if v.nil?
        ENV.delete(k)
      else
        ENV[k] = v
      end
    end
  end
end
