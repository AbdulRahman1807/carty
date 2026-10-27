#!/usr/bin/env ruby
# frozen_string_literal: true

# ==============================================================================
# Carty Backup Metadata Manifest & Integrity Verification (OPS-05)
#
# Generates and validates cryptographic manifest descriptors for paired
# database and Active Storage backup archives.
#
# Security Invariants:
# - Plaintext and ciphertext SHA-256 digests are recorded at snapshot creation.
# - The manifest records the AES-256-GCM key fingerprint (SHA-256 truncation),
#   preventing wrong-key attempts before touching large archives.
# - Artifact substitution, swapping, or silent truncation is detected and
#   rejected prior to restore execution.
# - Manifests are encrypted with AES-256-GCM before transport.
# ==============================================================================

require "json"
require "digest"
require "fileutils"
require "time"

class BackupManifest
  VERSION = "1.0"

  def self.generate(output_path, db_plain, db_enc, storage_plain, storage_enc, metadata_file: nil)
    raise ArgumentError, "Database plaintext file missing: #{db_plain}" unless File.exist?(db_plain)
    raise ArgumentError, "Database encrypted archive missing: #{db_enc}" unless File.exist?(db_enc)

    db_plain_sha = Digest::SHA256.file(db_plain).hexdigest
    db_enc_sha = Digest::SHA256.file(db_enc).hexdigest
    db_size = File.size(db_enc)

    storage_plain_sha = storage_plain && File.exist?(storage_plain) ? Digest::SHA256.file(storage_plain).hexdigest : nil
    storage_enc_sha = storage_enc && File.exist?(storage_enc) ? Digest::SHA256.file(storage_enc).hexdigest : nil
    storage_size = storage_enc && File.exist?(storage_enc) ? File.size(storage_enc) : nil

    extra_meta = {}
    if metadata_file && File.exist?(metadata_file)
      begin
        extra_meta = JSON.parse(File.read(metadata_file))
      rescue JSON::ParserError => e
        warn "⚠️ WARNING: Could not parse metadata file #{metadata_file}: #{e.message}"
      end
    end

    timestamp = extra_meta["timestamp"] || Time.now.utc.strftime("%Y%m%d_%H%M%S")
    consistency_mode = extra_meta["consistency_mode"] || ENV["BACKUP_MODE"] || "online"
    store_slug = extra_meta["store_slug"] || ENV["STORE_SLUG"] || "carty"
    db_filename = extra_meta["database_filename"] || File.basename(db_enc)
    storage_filename = extra_meta["storage_filename"] || (storage_enc ? File.basename(storage_enc) : nil)

    manifest = {
      "version" => VERSION,
      "timestamp" => timestamp,
      "store_slug" => store_slug,
      "created_at_utc" => Time.now.utc.iso8601,
      "consistency_mode" => consistency_mode,
      "database" => {
        "archive_filename" => db_filename,
        "plaintext_sha256" => db_plain_sha,
        "encrypted_sha256" => db_enc_sha,
        "size_bytes" => db_size,
        "table_count" => extra_meta["table_count"] || 0,
        "latest_migration" => extra_meta["latest_migration"] || "unknown",
      },
      "storage" => {
        "archive_filename" => storage_filename,
        "plaintext_sha256" => storage_plain_sha,
        "encrypted_sha256" => storage_enc_sha,
        "size_bytes" => storage_size,
        "file_count" => extra_meta["file_count"] || 0,
      },
      "crypto" => {
        "cipher" => "aes-256-gcm",
        "key_fingerprint" => resolve_key_fingerprint,
      },
    }

    File.write(output_path, JSON.pretty_generate(manifest))
    File.chmod(0600, output_path)
    puts "✅ Cryptographic manifest generated: #{output_path}"
    manifest
  end

  def self.verify_encrypted(manifest_path, db_enc, storage_enc = nil)
    manifest = load_manifest(manifest_path)

    # 1. Verify Key Fingerprint
    current_fingerprint = resolve_key_fingerprint
    if manifest.dig("crypto", "key_fingerprint") && current_fingerprint
      expected_fp = manifest["crypto"]["key_fingerprint"]
      if current_fingerprint != expected_fp
        raise "KEY FINGERPRINT MISMATCH: Manifest was encrypted with key '#{expected_fp}', " \
              "but active decryption key fingerprint is '#{current_fingerprint}'. Aborting before restoration."
      end
      puts "    ✅ Key fingerprint verified: #{current_fingerprint}"
    end

    # 2. Verify Database Encrypted Archive
    db_spec = manifest["database"] || raise("Manifest missing 'database' section")
    expected_db_file = db_spec["archive_filename"]
    raise "DATABASE ARCHIVE MISSING: File does not exist at '#{db_enc}'" unless db_enc && File.exist?(db_enc)

    actual_db_file = File.basename(db_enc)

    if expected_db_file != actual_db_file
      raise "DATABASE FILENAME MISMATCH: Manifest specifies archive '#{expected_db_file}', " \
            "but received '#{actual_db_file}'."
    end

    actual_db_sha = Digest::SHA256.file(db_enc).hexdigest
    expected_db_sha = db_spec["encrypted_sha256"]
    if actual_db_sha != expected_db_sha
      raise "DATABASE ARCHIVE CORRUPTION/TAMPERING: Expected SHA-256 '#{expected_db_sha}', " \
            "got '#{actual_db_sha}'. Archive was mutated, truncated, or tampered with."
    end
    puts "    ✅ Database encrypted archive verified (SHA-256: #{actual_db_sha[0..15]}...)"

    # 3. Verify Storage Encrypted Archive (if present in manifest)
    storage_spec = manifest["storage"]
    if storage_spec && storage_spec["archive_filename"]
      raise "STORAGE ARCHIVE MISSING: Manifest requires storage archive '#{storage_spec["archive_filename"]}'" unless storage_enc && File.exist?(storage_enc)

      expected_storage_file = storage_spec["archive_filename"]
      actual_storage_file = File.basename(storage_enc)
      if expected_storage_file != actual_storage_file
        raise "STORAGE FILENAME MISMATCH: Manifest specifies storage archive '#{expected_storage_file}', " \
              "but received '#{actual_storage_file}'."
      end

      actual_storage_sha = Digest::SHA256.file(storage_enc).hexdigest
      expected_storage_sha = storage_spec["encrypted_sha256"]
      if actual_storage_sha != expected_storage_sha
        raise "STORAGE ARCHIVE CORRUPTION/TAMPERING: Expected SHA-256 '#{expected_storage_sha}', " \
              "got '#{actual_storage_sha}'. Storage archive was mutated or substituted."
      end
      puts "    ✅ Storage encrypted archive verified (SHA-256: #{actual_storage_sha[0..15]}...)"
    end

    puts "✅ All encrypted backup artifacts match manifest specifications."
    true
  end

  def self.verify_decrypted(manifest_path, db_plain, storage_plain = nil)
    manifest = load_manifest(manifest_path)

    # 1. Verify Database Plaintext Checksum
    expected_db_plain_sha = manifest.dig("database", "plaintext_sha256")
    if expected_db_plain_sha && !db_plain.to_s.strip.empty?
      raise "DECRYPTED DATABASE FILE NOT FOUND: #{db_plain}" unless File.exist?(db_plain)

      actual_sha = Digest::SHA256.file(db_plain).hexdigest
      if actual_sha != expected_db_plain_sha
        raise "DECRYPTED DATABASE CHECKSUM MISMATCH: Expected plaintext SHA-256 '#{expected_db_plain_sha}', got '#{actual_sha}'"
      end
      puts "    ✅ Decrypted database plaintext checksum verified."
    end

    # 2. Verify Storage Plaintext Checksum
    expected_storage_plain_sha = manifest.dig("storage", "plaintext_sha256")
    if expected_storage_plain_sha && !storage_plain.to_s.strip.empty?
      raise "DECRYPTED STORAGE FILE NOT FOUND: #{storage_plain}" unless File.exist?(storage_plain)

      actual_sha = Digest::SHA256.file(storage_plain).hexdigest
      if actual_sha != expected_storage_plain_sha
        raise "DECRYPTED STORAGE CHECKSUM MISMATCH: Expected plaintext SHA-256 '#{expected_storage_plain_sha}', got '#{actual_sha}'"
      end
      puts "    ✅ Decrypted storage plaintext checksum verified."
    end

    true
  end

  def self.load_manifest(path)
    raise ArgumentError, "Manifest file not found: #{path}" unless File.exist?(path)

    JSON.parse(File.read(path))
  rescue JSON::ParserError => e
    raise "Corrupted or invalid JSON manifest at #{path}: #{e.message}"
  end

  def self.resolve_key_fingerprint
    key_file = ENV["BACKUP_ENCRYPTION_KEY_FILE"].to_s.strip
    env_key = ENV["BACKUP_ENCRYPTION_KEY"].to_s.strip

    key_material = if !env_key.empty?
                     env_key
    elsif !key_file.empty? && File.exist?(key_file)
                     File.read(key_file).strip
    end

    # rubocop:disable Rails/Blank
    return nil if key_material.nil? || key_material.empty?
    # rubocop:enable Rails/Blank

    derived_key = Digest::SHA256.digest(key_material)
    Digest::SHA256.hexdigest(derived_key)[0..15]
  end

  def self.verify_blobs(storage_dir, io_stream)
    raise ArgumentError, "Storage directory not found: #{storage_dir}" unless Dir.exist?(storage_dir)

    real_storage_root = begin
      File.realpath(storage_dir)
    rescue StandardError
      File.expand_path(storage_dir)
    end

    total_checked = 0
    missing = []
    unreadable = []
    symlinks = []
    path_escapes = []
    zero_byte = []
    size_mismatch = []
    invalid_keys = []
    malformed_records = []

    io_stream.each_line do |line|
      trimmed = line.strip
      next if trimmed.empty?

      parts = trimmed.split("|", -1)
      if parts.size < 2 || parts[0].empty?
        malformed_records << trimmed
        next
      end

      key = parts[0]
      size_str = parts[1]

      # 1. Key format safety check (must be safe alphanumeric string without path traversal)
      unless key =~ /\A[a-zA-Z0-9_\-]+\z/
        invalid_keys << key
        next
      end

      # Validate size_str is non-negative integer
      unless size_str =~ /\A\d+\z/
        malformed_records << "#{key}|#{size_str}"
        next
      end

      total_checked += 1
      part_a = key[0..1]
      part_b = key[2..3]

      # Candidate: Standard Rails disk service nested path (storage/ab/cd/abcdef...)
      candidate_nested = File.join(storage_dir, part_a, part_b, key)
      # Candidate: Legacy flat layout (storage/abcdef...)
      candidate_flat = File.join(storage_dir, key)
      found_path =
        if File.exist?(candidate_nested)
          candidate_nested
        elsif File.exist?(candidate_flat)
          candidate_flat
        end

      if found_path.nil?
        missing << key
        next
      end

      # Security: Reject symlinks to prevent arbitrary file reading or escape
      if File.symlink?(found_path)
        symlinks << key
        next
      end

      # Security: Ensure resolved path does not escape the storage root
      begin
        real_found = File.realpath(found_path)
        unless real_found.start_with?(real_storage_root + "/") || real_found == real_storage_root
          path_escapes << key
          next
        end
      rescue StandardError
        # Handled by missing / unreadable below
      end

      # Permissions: Ensure file is readable by current process
      unless File.readable?(found_path)
        unreadable << key
        next
      end

      # Exact size integrity:
      # Non-empty blobs must not have 0 bytes, and actual size must match expected size exactly
      expected_size = size_str.to_i
      actual_size = File.size(found_path)
      if expected_size.positive? && actual_size.zero?
        zero_byte << "#{key} (expected #{expected_size}B, got 0B)"
      elsif actual_size != expected_size
        size_mismatch << "#{key} (expected #{expected_size}B, got #{actual_size}B)"
      end
    end

    errors = []
    errors << "Missing on disk (#{missing.size}): #{missing.first(10).join(', ')}" unless missing.empty?
    errors << "Unreadable files (#{unreadable.size}): #{unreadable.first(10).join(', ')}" unless unreadable.empty?
    errors << "Forbidden symlinks (#{symlinks.size}): #{symlinks.first(10).join(', ')}" unless symlinks.empty?
    errors << "Path escapes (#{path_escapes.size}): #{path_escapes.first(10).join(', ')}" unless path_escapes.empty?
    errors << "Zero-byte truncated files (#{zero_byte.size}): #{zero_byte.first(10).join(', ')}" unless zero_byte.empty?
    errors << "Size mismatched files (#{size_mismatch.size}): #{size_mismatch.first(10).join(', ')}" unless size_mismatch.empty?
    errors << "Invalid key formats (#{invalid_keys.size}): #{invalid_keys.first(10).join(', ')}" unless invalid_keys.empty?
    errors << "Malformed records (#{malformed_records.size}): #{malformed_records.first(10).join(', ')}" unless malformed_records.empty?

    unless errors.empty?
      raise "ACTIVE STORAGE INTEGRITY GATE FAILED:\n" + errors.map { |e| "  - #{e}" }.join("\n")
    end

    puts "    ✅ Active Storage exhaustive disk verification passed: #{total_checked}/#{total_checked} blobs verified on disk."
    total_checked
  end
end

if __FILE__ == $PROGRAM_NAME
  action = ARGV[0]

  case action
  when "generate"
    out_file = ARGV[1]
    db_plain = ARGV[2]
    db_enc = ARGV[3]
    storage_plain = ARGV[4]
    storage_enc = ARGV[5]
    meta_file = ARGV[6]

    unless out_file && db_plain && db_enc
      warn "Usage: #{$PROGRAM_NAME} generate <out_json> <db_plain> <db_enc> [storage_plain] [storage_enc] [meta_json]"
      exit 1
    end

    BackupManifest.generate(out_file, db_plain, db_enc, storage_plain, storage_enc, metadata_file: meta_file)
  when "verify-encrypted"
    manifest_file = ARGV[1]
    db_enc = ARGV[2]
    storage_enc = ARGV[3]

    unless manifest_file && db_enc
      warn "Usage: #{$PROGRAM_NAME} verify-encrypted <manifest_json> <db_enc> [storage_enc]"
      exit 1
    end

    begin
      BackupManifest.verify_encrypted(manifest_file, db_enc, storage_enc)
    rescue StandardError => e
      warn "❌ MANIFEST VERIFICATION FAILED: #{e.message}"
      exit 1
    end
  when "verify-decrypted"
    manifest_file = ARGV[1]
    db_plain = ARGV[2]
    storage_plain = ARGV[3]

    unless manifest_file && db_plain
      warn "Usage: #{$PROGRAM_NAME} verify-decrypted <manifest_json> <db_plain> [storage_plain]"
      exit 1
    end

    begin
      BackupManifest.verify_decrypted(manifest_file, db_plain, storage_plain)
    rescue StandardError => e
      warn "❌ PLAINTEXT INTEGRITY VERIFICATION FAILED: #{e.message}"
      exit 1
    end
  when "verify-blobs"
    storage_dir = ARGV[1]
    unless storage_dir
      warn "Usage: #{$PROGRAM_NAME} verify-blobs <storage_dir> < stream"
      exit 1
    end

    begin
      BackupManifest.verify_blobs(storage_dir, $stdin)
    rescue StandardError => e
      warn "❌ ACTIVE STORAGE INTEGRITY FAILED: #{e.message}"
      exit 1
    end
  else
    warn "Usage: #{$PROGRAM_NAME} <generate|verify-encrypted|verify-decrypted|verify-blobs> [args...]"
    exit 1
  end
end
