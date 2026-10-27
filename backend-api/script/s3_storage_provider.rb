#!/usr/bin/env ruby
# frozen_string_literal: true

# ==============================================================================
# Carty Production Offsite S3 Storage Provider (OPS-05)
#
# Provides authenticated, encrypted offsite transport to Amazon S3 and
# S3-compatible object stores (Cloudflare R2, MinIO, LocalStack, mock servers).
#
# Capabilities:
# - Streaming upload and download with atomic file handling
# - Automatic multipart upload for large files (>15MB) with chunk retry
# - Interrupted multipart upload cleanup
# - Prefix and bucket auto-resolution from BACKUP_OFFSITE_DESTINATION (s3://...)
# - Discovery and download of complete timestamped backup sets (manifest, DB, storage)
# - Least-privilege IAM compliance (operates with PutObject only on backup host)
# - Secret redaction in logs and error messages
# ==============================================================================

begin
  require "bundler/setup"
rescue LoadError
  # ignore if running in environment where bundler/setup is pre-loaded or unavailable
end

require "fileutils"
require "digest"
require "securerandom"
require "uri"

begin
  require "aws-sdk-s3"
rescue LoadError
  warn "❌ ERROR: aws-sdk-s3 gem is required. Run 'bundle install'."
  exit 1
end

class S3StorageProvider
  MULTIPART_THRESHOLD = 15 * 1024 * 1024 # 15 MB threshold for multipart upload
  CHUNK_SIZE = 5 * 1024 * 1024          # 5 MB parts
  MAX_RETRIES = 3

  attr_reader :client, :resource, :bucket_name, :region, :endpoint, :prefix

  def initialize(bucket_name: nil, region: nil, endpoint: nil, prefix: nil, stub_responses: false)
    @bucket_name = bucket_name || resolve_bucket_name
    @prefix = prefix || resolve_key_prefix
    @region = region || ENV["AWS_REGION"] || ENV["AWS_DEFAULT_REGION"] || "us-east-1"
    @endpoint = endpoint || ENV["AWS_S3_ENDPOINT"]

    client_opts = {
      region: @region,
      retry_limit: MAX_RETRIES,
      retry_backoff: ->(attempt) { Kernel.sleep(0.2 * (2**attempt)) },
      instance_profile_credentials_timeout: 1,
    }
    client_opts[:stub_responses] = true if stub_responses

    # Custom endpoint configuration (MinIO, Cloudflare R2, LocalStack, test mocks)
    if @endpoint && !@endpoint.strip.empty?
      client_opts[:endpoint] = @endpoint.strip
      client_opts[:force_path_style] = ENV.fetch("AWS_S3_FORCE_PATH_STYLE", "true") == "true"
      # Provide dummy credentials if none configured so test endpoints work without IMDS probe
      unless ENV["AWS_ACCESS_KEY_ID"] && ENV["AWS_SECRET_ACCESS_KEY"]
        client_opts[:access_key_id] = "mock-access-key"
        client_opts[:secret_access_key] = "mock-secret-key"
      end
    end

    # Explicit credentials if provided in environment
    if ENV["AWS_ACCESS_KEY_ID"] && ENV["AWS_SECRET_ACCESS_KEY"]
      client_opts[:access_key_id] = ENV["AWS_ACCESS_KEY_ID"].strip
      client_opts[:secret_access_key] = ENV["AWS_SECRET_ACCESS_KEY"].strip
      client_opts[:session_token] = ENV["AWS_SESSION_TOKEN"].strip if ENV["AWS_SESSION_TOKEN"]
    end

    @client = Aws::S3::Client.new(client_opts)
    @resource = Aws::S3::Resource.new(client: @client)
    @transfer_manager = Aws::S3::TransferManager.new(client: @client)
  end

  def full_key(key)
    clean_key = key.to_s.sub(%r{\A/+}, "")
    # rubocop:disable Rails/Blank
    if @prefix.nil? || @prefix.empty? || clean_key.start_with?(@prefix)
      clean_key
    else
      "#{@prefix}#{clean_key}"
    end
    # rubocop:enable Rails/Blank
  end

  def upload_file(local_path, s3_key = nil, metadata: {})
    raise ArgumentError, "Local file not found: #{local_path}" unless File.exist?(local_path)

    target_key = full_key(s3_key || File.basename(local_path))
    file_size = File.size(local_path)
    file_checksum = Digest::SHA256.file(local_path).hexdigest

    clean_metadata = metadata.transform_keys(&:to_s).transform_values(&:to_s)
    clean_metadata["sha256-checksum"] = file_checksum
    clean_metadata["uploaded-by"] = "carty-ops-05-backup"

    puts "--> [S3 Upload] Uploading #{File.basename(local_path)} (#{format_bytes(file_size)}) to s3://#{@bucket_name}/#{target_key}..."

    # Use AWS SDK's TransferManager which automatically selects single-part
    # or multipart upload with threaded chunk workers and retry logic
    @transfer_manager.upload_file(
      local_path,
      bucket: @bucket_name,
      key: target_key,
      multipart_threshold: MULTIPART_THRESHOLD,
      metadata: clean_metadata
    )

    puts "    ✅ S3 Upload complete: s3://#{@bucket_name}/#{target_key} (SHA-256: #{file_checksum[0..15]}...)"
    {
      success: true,
      bucket: @bucket_name,
      key: target_key,
      size: file_size,
      checksum: file_checksum,
    }
  rescue Aws::S3::Errors::ServiceError => e
    sanitized_msg = sanitize_error(e.message)
    warn "❌ ERROR: S3 Upload failed for #{target_key}: #{sanitized_msg}"
    raise
  rescue StandardError => e
    sanitized_msg = sanitize_error(e.message)
    warn "❌ ERROR: Upload encountered unexpected error: #{sanitized_msg}"
    raise
  end

  def download_file(s3_key, local_path)
    target_key = full_key(s3_key)
    target_bucket = @resource.bucket(@bucket_name)
    target_object = target_bucket.object(target_key)

    raise "Remote S3 object does not exist: s3://#{@bucket_name}/#{target_key}" unless target_object.exists?

    destination_dir = File.dirname(local_path)
    FileUtils.mkdir_p(destination_dir)

    tmp_path = "#{local_path}.tmp_dl_#{SecureRandom.hex(6)}"

    puts "--> [S3 Download] Downloading s3://#{@bucket_name}/#{target_key} to #{local_path}..."
    @transfer_manager.download_file(
      tmp_path,
      bucket: @bucket_name,
      key: target_key
    )

    FileUtils.mv(tmp_path, local_path)
    File.chmod(0600, local_path)

    downloaded_size = File.size(local_path)
    puts "    ✅ S3 Download complete: #{local_path} (#{format_bytes(downloaded_size)})"
    {
      success: true,
      bucket: @bucket_name,
      key: target_key,
      local_path: local_path,
      size: downloaded_size,
    }
  rescue Aws::S3::Errors::ServiceError => e
    FileUtils.rm_f(tmp_path) if tmp_path && File.exist?(tmp_path)
    sanitized_msg = sanitize_error(e.message)
    warn "❌ ERROR: S3 Download failed for #{target_key}: #{sanitized_msg}"
    raise
  rescue StandardError => e
    FileUtils.rm_f(tmp_path) if tmp_path && File.exist?(tmp_path)
    sanitized_msg = sanitize_error(e.message)
    warn "❌ ERROR: Download encountered unexpected error: #{sanitized_msg}"
    raise
  end

  def list_objects(prefix: nil)
    search_prefix = full_key(prefix || "")
    target_bucket = @resource.bucket(@bucket_name)

    items = []
    target_bucket.objects(prefix: search_prefix).each do |obj|
      items << {
        key: obj.key,
        size: obj.size,
        last_modified: obj.last_modified,
      }
    end
    items
  rescue Aws::S3::Errors::ServiceError => e
    warn "❌ ERROR: Listing S3 objects failed: #{sanitize_error(e.message)}"
    raise
  end

  def object_exists?(s3_key)
    target_key = full_key(s3_key)
    @resource.bucket(@bucket_name).object(target_key).exists?
  end

  def delete_object(s3_key)
    target_key = full_key(s3_key)
    @resource.bucket(@bucket_name).object(target_key).delete
  end

  def abort_incomplete_multipart_uploads(prefix: nil, older_than_seconds: 86_400)
    search_prefix = full_key(prefix || "")
    target_bucket = @resource.bucket(@bucket_name)
    now = Time.now.utc
    aborted_count = 0

    puts "--> Inspecting incomplete multipart uploads in s3://#{@bucket_name}/#{search_prefix} (older than #{older_than_seconds}s)..."

    target_bucket.multipart_uploads(prefix: search_prefix).each do |mp|
      age = now - mp.initiated
      if age >= older_than_seconds
        puts "    Aborting stale multipart upload: key='#{mp.key}', id='#{mp.id}' (age: #{age.to_i}s)"
        mp.abort
        aborted_count += 1
      end
    end

    puts "    ✅ Multipart cleanup complete: aborted #{aborted_count} stale uploads."
    aborted_count
  rescue Aws::S3::Errors::ServiceError => e
    sanitized = sanitize_error(e.message)
    warn "❌ ERROR: Cleaning incomplete multipart uploads failed: #{sanitized}"
    raise
  end

  def latest_backup_timestamp(prefix: nil)
    objects = list_objects(prefix: prefix)
    manifests = objects.select { |o| o[:key] =~ /carty_manifest_(\d{8}_\d{6})\.json\.enc\z/ }

    return nil if manifests.empty?

    manifests.map do |m|
      m[:key].match(/carty_manifest_(\d{8}_\d{6})\.json\.enc\z/)[1]
    end.max
  end

  def download_backup_set(timestamp, destination_dir)
    FileUtils.mkdir_p(destination_dir)
    objects = list_objects

    matching = objects.select { |o| o[:key].include?(timestamp) && o[:key].end_with?(".enc") }
    raise "No backup artifacts found in s3://#{@bucket_name} for timestamp '#{timestamp}'" if matching.empty?

    puts "--> Found #{matching.size} backup artifacts for timestamp #{timestamp}:"
    downloaded = []

    matching.each do |obj|
      filename = File.basename(obj[:key])
      dest_file = File.join(destination_dir, filename)
      download_file(obj[:key], dest_file)
      downloaded << dest_file
    end

    puts "    ✅ Backup set for timestamp #{timestamp} downloaded successfully (#{downloaded.size} files)."
    downloaded
  end

  def check_connection(role = nil)
    puts "--> Checking connection to s3://#{@bucket_name} (region: #{@region})..."
    target_role = role ? role.to_s.downcase.to_sym : nil

    # Test Uploader Role capabilities (s3:ListBucketMultipartUploads)
    if target_role == :uploader || target_role.nil?
      begin
        @client.list_multipart_uploads(bucket: @bucket_name, max_uploads: 1)
        puts "    ✅ S3 connection verified for UPLOADER role (bucket accessible, multipart inspection allowed)."
        return true if target_role == :uploader
      rescue Aws::S3::Errors::AccessDenied => e
        if target_role == :uploader
          warn "❌ ERROR: S3 connection check failed for UPLOADER role on '#{@bucket_name}': Access denied to list multipart uploads: #{sanitize_error(e.message)}"
          return false
        end
      rescue Aws::S3::Errors::ServiceError => e
        warn "❌ ERROR: S3 connection check failed for bucket '#{@bucket_name}': #{sanitize_error(e.message)}"
        return false
      end
    end

    # Test Reader Role capabilities (s3:ListBucket)
    if target_role == :reader || target_role.nil?
      begin
        @client.list_objects_v2(bucket: @bucket_name, max_keys: 1)
        puts "    ✅ S3 connection verified for READER role (bucket accessible, object listing allowed)."
        return true
      rescue Aws::S3::Errors::AccessDenied => e
        if target_role == :reader
          warn "❌ ERROR: S3 connection check failed for READER role on '#{@bucket_name}': Access denied to list objects: #{sanitize_error(e.message)}"
          return false
        end
      rescue Aws::S3::Errors::ServiceError => e
        warn "❌ ERROR: S3 connection check failed for bucket '#{@bucket_name}': #{sanitize_error(e.message)}"
        return false
      end
    end

    warn "❌ ERROR: S3 connection verification failed: Neither uploader (s3:ListBucketMultipartUploads) nor reader (s3:ListBucket) permissions were granted on '#{@bucket_name}'."
    false
  rescue Aws::S3::Errors::ServiceError => e
    warn "❌ ERROR: S3 connection check failed for bucket '#{@bucket_name}': #{sanitize_error(e.message)}"
    false
  end

  private

  def resolve_bucket_name
    dest = ENV["BACKUP_OFFSITE_DESTINATION"].to_s.strip
    if dest.start_with?("s3://")
      uri = URI.parse(dest)
      uri.host || uri.path.split("/").compact.first
    elsif ENV["AWS_S3_BUCKET"] && !ENV["AWS_S3_BUCKET"].strip.empty?
      ENV["AWS_S3_BUCKET"].strip
    else
      store = ENV["STORE_SLUG"] || "carty"
      "carty-backups-#{store}"
    end
  end

  def resolve_key_prefix
    dest = ENV["BACKUP_OFFSITE_DESTINATION"].to_s.strip
    if dest.start_with?("s3://")
      uri = URI.parse(dest)
      path = uri.path.to_s.sub(%r{\A/+}, "").sub(%r{/+\z}, "")
      path.empty? ? "" : "#{path}/"
    elsif ENV["AWS_S3_PREFIX"] && !ENV["AWS_S3_PREFIX"].strip.empty?
      pfx = ENV["AWS_S3_PREFIX"].strip.sub(%r{\A/+}, "").sub(%r{/+\z}, "")
      pfx.empty? ? "" : "#{pfx}/"
    else
      ""
    end
  end

  def format_bytes(bytes)
    return "0 B" if bytes.nil? || bytes.zero?

    units = %w[B KB MB GB TB]
    exp = (Math.log(bytes) / Math.log(1024)).to_i
    exp = units.size - 1 if exp >= units.size
    format("%.2f %s", bytes.to_f / (1024**exp), units[exp])
  end

  def sanitize_error(msg)
    sanitized = msg.to_s
    # Redact AWS Secret Keys if leaked in error messages
    sanitized = sanitized.gsub(/[A-Za-z0-9\/+=]{40}/, "[REDACTED_SECRET]")
    sanitized = sanitized.gsub(/AKIA[0-9A-Z]{16}/, "[REDACTED_ACCESS_KEY]")
    sanitized
  end
end

# ------------------------------------------------------------------------------
# CLI Entry Point
# ------------------------------------------------------------------------------
if __FILE__ == $PROGRAM_NAME
  action = ARGV[0]
  first_arg = ARGV[1]
  second_arg = ARGV[2]

  provider = S3StorageProvider.new

  case action
  when "upload"
    unless first_arg
      warn "Usage: #{$PROGRAM_NAME} upload <local_file> [s3_key]"
      exit 1
    end
    provider.upload_file(first_arg, second_arg)
  when "download"
    unless first_arg && second_arg
      warn "Usage: #{$PROGRAM_NAME} download <s3_key> <local_file>"
      exit 1
    end
    provider.download_file(first_arg, second_arg)
  when "list"
    prefix = first_arg || ""
    items = provider.list_objects(prefix: prefix)
    puts "Found #{items.size} objects in s3://#{provider.bucket_name}/#{prefix}:"
    items.each do |item|
      puts "  - #{item[:key]} (#{item[:size]} bytes, modified #{item[:last_modified]})"
    end
  when "exists"
    unless first_arg
      warn "Usage: #{$PROGRAM_NAME} exists <s3_key>"
      exit 1
    end
    if provider.object_exists?(first_arg)
      puts "YES"
      exit 0
    else
      puts "NO"
      exit 1
    end
  when "check"
    role = first_arg # optional role: "uploader" or "reader"
    if provider.check_connection(role)
      puts "✅ S3 connection check PASSED."
      exit 0
    else
      warn "❌ S3 connection check FAILED."
      exit 1
    end
  when "cleanup-multiparts"
    older_than = (first_arg || 86_400).to_i
    provider.abort_incomplete_multipart_uploads(older_than_seconds: older_than)
  when "latest-timestamp"
    ts = provider.latest_backup_timestamp(prefix: first_arg)
    if ts
      puts ts
      exit 0
    else
      warn "No manifests found in s3://#{provider.bucket_name}/#{first_arg}"
      exit 1
    end
  when "download-set"
    unless first_arg && second_arg
      warn "Usage: #{$PROGRAM_NAME} download-set <timestamp> <destination_dir>"
      exit 1
    end
    provider.download_backup_set(first_arg, second_arg)
  else
    warn "Usage: #{$PROGRAM_NAME} <upload|download|list|exists|check|cleanup-multiparts|latest-timestamp|download-set> [args...]"
    exit 1
  end
end
