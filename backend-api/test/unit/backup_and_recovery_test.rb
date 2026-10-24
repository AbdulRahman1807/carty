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

  def setup
    @tmpdir = Dir.mktmpdir("carty_backup_test_")
  end

  def teardown
    FileUtils.rm_rf(@tmpdir)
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
      database: current_db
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
    stdout, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    assert status.success?, "Encryption failed: #{stderr}"
    assert File.exist?(enc_file)
    assert_equal 0600, File.stat(enc_file).mode & 0777

    # Decrypt
    stdout, stderr, status = Open3.capture3(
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
    stdout, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => test_key },
      "ruby", CRYPTO_SCRIPT, "decrypt", enc_file, dec_file
    )
    refute status.success?, "Tampered archive must not be accepted"
    assert_equal 3, status.exitstatus, "Tampered archive must exit with code 3"
    assert_match(/CRYPTOGRAPHIC INTEGRITY ERROR/, stderr)
    refute File.exist?(dec_file), "Partial plaintext must be deleted on tag verification failure"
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
    stdout, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => wrong_key },
      "ruby", CRYPTO_SCRIPT, "decrypt", enc_file, dec_file
    )
    refute status.success?, "Decryption with wrong key must fail"
    assert_equal 3, status.exitstatus, "Wrong-key decryption must exit with code 3"
    refute File.exist?(dec_file)
  end

  test "backup_crypto aborts with exit code 1 when key is missing" do
    plain_file = File.join(@tmpdir, "sample.txt")
    enc_file = File.join(@tmpdir, "sample.txt.enc")
    File.write(plain_file, "Test content")

    _out, stderr, status = Open3.capture3(
      { "BACKUP_ENCRYPTION_KEY" => "", "BACKUP_ENCRYPTION_KEY_FILE" => "" },
      "ruby", CRYPTO_SCRIPT, "encrypt", plain_file, enc_file
    )
    refute status.success?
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
      "STORAGE_DIR" => File.join(@tmpdir, "storage")
    }

    cmd = %{
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "/tmp/dummy.sql.gz.enc"
    }

    _out, stderr, status = Open3.capture3(env, "bash", "-c", cmd)
    refute status.success?, "Must fail when offsite replication is required but unconfigured"
    assert_match(/Offsite backup is marked as required.*neither BACKUP_OFFSITE_DESTINATION nor BACKUP_OFFSITE_COMMAND is configured/, stderr)
  end

  test "backup script offsite command hook executes and fails when command exits non-zero" do
    env = {
      "BACKUP_OFFSITE_COMMAND" => "false",
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32)
    }

    cmd = %{
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "/tmp/dummy.sql.gz.enc"
    }

    _out, stderr, status = Open3.capture3(env, "bash", "-c", cmd)
    refute status.success?, "Failing offsite command hook must exit with non-zero status"
    assert_match(/BACKUP_OFFSITE_COMMAND failed/, stderr)
  end

  test "backup script offsite destination directory copies archives safely without key leakage" do
    offsite_dir = File.join(@tmpdir, "offsite_vault")
    dummy_enc = File.join(@tmpdir, "carty_backup_test.sql.gz.enc")
    File.write(dummy_enc, "mock_encrypted_payload")

    env = {
      "BACKUP_OFFSITE_DESTINATION" => offsite_dir,
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32)
    }

    cmd = %{
      source "#{BACKUP_SCRIPT}" 2>/dev/null || true
      sync_archive_offsite "#{dummy_enc}"
    }

    stdout, _err, status = Open3.capture3(env, "bash", "-c", cmd)
    assert status.success?
    assert File.exist?(File.join(offsite_dir, "carty_backup_test.sql.gz.enc"))
    refute File.exist?(File.join(offsite_dir, ".backup_key")), "Encryption keys must never be in offsite storage"
  end

  # --- Restore Safety & Destructive Safeguard Tests ---

  test "restore command rejects execution when TARGET_DB is omitted and does not default to live db" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "" # omitted
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    refute status.success?, "Restore without TARGET_DB must fail"
    assert_match(/TARGET_DB must be explicitly specified/, stderr)
  end

  test "restore command rejects restoring into live database without ALLOW_PRODUCTION_OVERWRITE=yes" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "POSTGRES_DB" => "ecommerce_production",
      "TARGET_DB" => "ecommerce_production",
      "ALLOW_PRODUCTION_OVERWRITE" => "no"
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    refute status.success?, "Live database overwrite without explicit flag must fail"
    assert_match(/CRITICAL SAFETY GUARD.*matches the configured live database/, stderr)
  end

  test "restore command rejects invalid database names or PostgreSQL system catalogs" do
    dummy_enc = File.join(@tmpdir, "dummy.sql.gz.enc")
    File.write(dummy_enc, "mock_payload")

    # SQL injection attempt / invalid characters
    env = {
      "BACKUP_ENCRYPTION_KEY" => SecureRandom.hex(32),
      "TARGET_DB" => "drop_db;--malicious"
    }
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    refute status.success?
    assert_match(/Invalid target database name/, stderr)

    # System catalog protection
    env["TARGET_DB"] = "postgres"
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    refute status.success?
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
      "CONFIRM_DESTRUCTIVE_RESTORE" => "no"
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc, dummy_storage_enc)
    refute status.success?, "Restoring into non-empty storage without confirmation must fail"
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
    refute dump_status.success?, "pg_dump must fail when given an expired/committed snapshot"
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
      "PGPASSWORD" => "incorrect_password_that_fails_auth"
    }

    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    refute status.success?, "Restore must abort when PostgreSQL authentication fails"
    assert_match(/Failed to authenticate to PostgreSQL server/, stderr)
  end

  test "disposable database negative test: unconfirmed restore preserves sentinel records" do
    db = active_test_db_config
    sentinel_db = "ecommerce_sentinel_negative_test_#{SecureRandom.hex(4)}"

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
        "CONFIRM_DESTRUCTIVE_RESTORE" => "no"
      }
      _out_a, err_a, status_a = Open3.capture3(env_a, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
      refute status_a.success?, "Restore without confirmation must fail"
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
        "CONFIRM_DESTRUCTIVE_RESTORE" => "no"
      }
      _out_b, err_b, status_b = Open3.capture3(env_b, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
      refute status_b.success?, "ALLOW_PRODUCTION_OVERWRITE must not bypass existing database check"
      assert_match(/already exists.*CONFIRM_DESTRUCTIVE_RESTORE=yes/m, err_b)

      check_b, _e, _s = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", sentinel_db, "-t", "-A", "-c", "SELECT secret_token FROM sentinel_vault;")
      assert_equal "SENTINEL_IMMUTABLE_CANARY", check_b.strip, "Sentinel record must remain intact"
    ensure
      Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "DROP DATABASE IF EXISTS #{sentinel_db};")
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
    refute File.exist?(sample_file), "Live file was deleted concurrently"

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
    refute_equal File.stat(sample_file).ino, File.stat(snapshotted_file).ino,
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
    out, err, status = Open3.capture3(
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

    app = ->(env) {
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

    refute server_thread.alive?, "Puma server thread must terminate after draining"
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

    out, err, status = Open3.capture3(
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

    refute worker_thread.alive?, "Worker thread must terminate after draining"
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

    out, err, status = Open3.capture3(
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

    refute worker_thread.alive?, "Worker thread must terminate when shutdown timeout expires"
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

    out, err, status = Open3.capture3(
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
        ) do |sin, sout, wait_thr|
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
      "TARGET_DB" => "disposable_db"
    }

    # Missing database archive
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", "/nonexistent/archive.sql.gz.enc")
    refute status.success?, "Restore must fail when database archive does not exist"
    assert_match(/Database encrypted archive not found/, stderr)

    # Missing storage archive
    dummy_db_enc = File.join(@tmpdir, "valid_db.sql.gz.enc")
    File.write(dummy_db_enc, "mock_data")
    _out, stderr, status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_db_enc, "/nonexistent/storage.tar.gz.enc")
    refute status.success?, "Restore must fail when specified storage archive does not exist"
    assert_match(/Storage encrypted archive not found/, stderr)
  end

  test "backup and restore logs do not expose secrets or encryption keys" do
    secret_key = "sensitive_secret_key_#{SecureRandom.hex(16)}"
    db_pass = ENV.fetch("POSTGRES_PASSWORD", "password")

    env = {
      "BACKUP_ENCRYPTION_KEY" => secret_key,
      "TARGET_DB" => "disposable_redaction_db"
    }

    dummy_enc = File.join(@tmpdir, "sample.sql.gz.enc")
    File.write(dummy_enc, "mock_data")

    stdout, stderr, _status = Open3.capture3(env, "bash", BACKUP_SCRIPT, "restore", dummy_enc)
    combined_log = "#{stdout}\n#{stderr}"

    refute_includes combined_log, secret_key, "Logs must never print BACKUP_ENCRYPTION_KEY"
    refute_includes combined_log, "PGPASSWORD=#{db_pass}", "Logs must never print raw PGPASSWORD assignment"
  end

  test "disposable end-to-end backup and restore verifies sentinel record and storage checksum" do
    db = active_test_db_config

    source_db = "ecommerce_src_e2e_#{SecureRandom.hex(4)}"
    target_db = "ecommerce_dst_e2e_#{SecureRandom.hex(4)}"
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
        "BACKUP_OFFSITE_REQUIRED" => "false"
      }
      out_b, err_b, status_b = Open3.capture3(env_backup, "bash", BACKUP_SCRIPT, "backup")
      assert status_b.success?, "Backup failed: #{err_b}\n#{out_b}"

      db_archives = Dir.glob(File.join(backup_vault, "carty_backup_*.sql.gz.enc"))
      storage_archives = Dir.glob(File.join(backup_vault, "carty_storage_*.tar.gz.enc"))
      assert_equal 1, db_archives.size
      assert_equal 1, storage_archives.size
      db_enc_file = db_archives.first
      storage_enc_file = storage_archives.first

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
        "CONFIRM_DESTRUCTIVE_RESTORE" => "yes"
      }
      out_r, err_r, status_r = Open3.capture3(env_restore, "bash", BACKUP_SCRIPT, "restore", db_enc_file, storage_enc_file)
      assert status_r.success?, "Restore failed: #{err_r}\n#{out_r}"

      # 6. Verify target database sentinel integrity
      out_q, _, status_q = Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", target_db, "-t", "-A", "-c", "SELECT token FROM sentinel_proof;")
      assert status_q.success?
      assert_equal "CANARY_OPS06_VALIDATED", out_q.strip, "Restored database must contain original pre-mutation sentinel"

      # 7. Verify restored storage file integrity and checksum
      restored_file = File.join(dst_storage, "product_hero_blob.png")
      assert File.exist?(restored_file), "Restored storage file must exist"
      assert_equal expected_checksum, Digest::SHA256.file(restored_file).hexdigest, "Restored file checksum must match original"
    ensure
      Open3.capture3({ "PGPASSWORD" => db[:password] }, "psql", "-h", db[:host], "-p", db[:port], "-U", db[:user], "-d", "postgres", "-c", "DROP DATABASE IF EXISTS #{source_db}; DROP DATABASE IF EXISTS #{target_db};")
    end
  end
end
