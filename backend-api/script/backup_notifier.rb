#!/usr/bin/env ruby
# frozen_string_literal: true

# ==============================================================================
# Carty Backup Notification Webhook Client (OPS-05)
#
# Sends structured event notifications for backup operations (success, failure).
#
# Requirements:
# - Strictly sanitizes and redacts secrets, keys, and credentials from payload
# - Delivery failures are prominently logged and made observable
# - Configured via BACKUP_NOTIFICATION_WEBHOOK
# - Fails closed if BACKUP_NOTIFICATION_REQUIRED=true and delivery fails
# ==============================================================================

require "net/http"
require "uri"
require "json"
require "time"

class BackupNotifier
  TIMEOUT_SECONDS = 5
  MAX_RETRIES = 2

  def self.notify(status, message, details: {}, webhook_url: nil)
    webhook = webhook_url || ENV["BACKUP_NOTIFICATION_WEBHOOK"].to_s.strip
    required = ENV["BACKUP_NOTIFICATION_REQUIRED"].to_s.downcase == "true"

    if webhook.empty?
      if required
        warn "❌ ERROR: BACKUP_NOTIFICATION_REQUIRED is true but BACKUP_NOTIFICATION_WEBHOOK is not configured!"
        return false
      end
      return true
    end

    payload = build_payload(status, message, details)
    sanitized_payload = sanitize_recursively(payload)

    success = send_webhook(webhook, sanitized_payload)
    if !success && required
      warn "❌ ERROR: Backup notification delivery failed and BACKUP_NOTIFICATION_REQUIRED is set."
      return false
    end

    success
  end

  def self.build_payload(status, message, details)
    {
      "app" => "carty",
      "environment" => ENV["RAILS_ENV"] || "production",
      "store_slug" => ENV["STORE_SLUG"] || "carty",
      "timestamp" => Time.now.utc.iso8601,
      "event" => "carty.backup.#{status}",
      "status" => status.to_s,
      "message" => sanitize_string(message.to_s),
      "details" => details,
    }
  end

  def self.send_webhook(webhook_url, payload)
    uri = URI.parse(webhook_url)
    json_body = JSON.generate(payload)

    attempts = 0
    while attempts <= MAX_RETRIES
      attempts += 1
      begin
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.open_timeout = TIMEOUT_SECONDS
        http.read_timeout = TIMEOUT_SECONDS

        req = Net::HTTP::Post.new(uri.request_uri)
        req["Content-Type"] = "application/json"
        req["User-Agent"] = "Carty-BackupNotifier/1.0"
        req.body = json_body

        res = http.request(req)
        if res.is_a?(Net::HTTPSuccess)
          puts "    ✅ Backup notification delivered to webhook (#{res.code} #{res.message})"
          return true
        else
          warn "⚠️ WARNING: Webhook delivery attempt #{attempts} returned HTTP #{res.code}: #{res.body.to_s[0..200]}"
        end
      rescue StandardError => e
        warn "⚠️ WARNING: Webhook delivery attempt #{attempts} encountered error: #{sanitize_string(e.message)}"
      end
      sleep(0.5 * attempts) if attempts <= MAX_RETRIES
    end

    warn "❌ ERROR: Failed to deliver backup notification to webhook after #{attempts} attempts!"
    false
  rescue URI::InvalidURIError => e
    warn "❌ ERROR: Invalid BACKUP_NOTIFICATION_WEBHOOK URI: #{sanitize_string(e.message)}"
    false
  end

  def self.sanitize_string(str)
    return "" if str.nil?

    sanitized = str.to_s.dup
    # Redact AWS secrets
    # A whole 40-character token with both cases, not any 40 characters of a longer file path.
    sanitized.gsub!(%r{(?<![A-Za-z0-9/+])(?=[A-Za-z0-9/+]{0,39}[a-z])(?=[A-Za-z0-9/+]{0,39}[A-Z])[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+])}, "[REDACTED_SECRET]")
    sanitized.gsub!(/AKIA[0-9A-Z]{16}/, "[REDACTED_ACCESS_KEY]")
    # Redact database password in URLs
    sanitized.gsub!(%r{://([^:]+):([^@]+)@}, '://\1:[REDACTED_PASSWORD]@')
    # Redact explicit hex keys (32 or 64 char hex strings)
    sanitized.gsub!(/\b[0-9a-fA-F]{64}\b/, "[REDACTED_HEX_KEY]")
    # Redact common env variables if present
    %w[BACKUP_ENCRYPTION_KEY POSTGRES_PASSWORD DATABASE_PASSWORD AWS_SECRET_ACCESS_KEY].each do |var|
      val = ENV[var].to_s.strip
      sanitized.gsub!(val, "[REDACTED_ENV_SECRET]") if val.length >= 6
    end
    sanitized
  end

  def self.sanitize_recursively(obj)
    case obj
    when Hash
      obj.each_with_object({}) do |(k, v), h|
        cleaned_key = sanitize_string(k.to_s)
        h[cleaned_key] = sanitize_recursively(v)
      end
    when Array
      obj.map { |elem| sanitize_recursively(elem) }
    when String
      sanitize_string(obj)
    when Numeric, TrueClass, FalseClass, NilClass
      obj
    else
      sanitize_string(obj.to_s)
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  status = ARGV[0]
  message = ARGV[1]
  meta_arg = ARGV[2]

  unless %w[success failure info warning].include?(status) && message
    warn "Usage: #{$PROGRAM_NAME} <success|failure|info|warning> <message> [details_json_or_file]"
    exit 1
  end

  details = {}
  if meta_arg && !meta_arg.strip.empty?
    details = if File.exist?(meta_arg)
                JSON.parse(File.read(meta_arg)) rescue { "raw_file" => meta_arg }
    else
                JSON.parse(meta_arg) rescue { "note" => meta_arg }
    end
  end

  success = BackupNotifier.notify(status, message, details: details)
  exit(success ? 0 : 1)
end
