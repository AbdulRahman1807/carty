require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Do not reload code between requests
  config.enable_reloading = false

  # Eager load code on boot
  config.eager_load = true

  # Disable full error reports
  config.consider_all_requests_local = false

  # Force SSL and secure cookies in production
  config.force_ssl = ENV.fetch("FORCE_SSL", "true") == "true"
  config.assume_ssl = ENV.fetch("ASSUME_SSL", "true") == "true"
  # The container health check calls /up over plain HTTP on localhost: never redirect it.
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Host Authorization
  # Each client deployment must set its own domain; there is deliberately no default.
  production_host = ENV.fetch("APP_HOST") { raise KeyError, "APP_HOST must be set to this store's domain (e.g. shop.example.com)" }
  config.hosts << production_host
  # The one alias nginx can serve (ENABLE_WWW_ALIAS), not every subdomain.
  config.hosts << "www.#{production_host}"
  config.hosts << "localhost" if ENV["ALLOW_LOCAL_HOST"] == "true"
  # The name the storefront's server-side rendering uses to reach this API inside the private
  # network (the `backend` service in docker-compose.prod.yml). Server-side fetch cannot send the
  # public Host header, so that internal name is allowed explicitly.
  config.hosts << ENV["INTERNAL_API_HOST"] if ENV["INTERNAL_API_HOST"].present?
  # The container health check (docker-compose.prod.yml) sends Host: localhost:3000.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  # Cache public files for 1 year
  config.public_file_server.headers = {
    "cache-control" => "public, max-age=#{1.year.to_i}",
  }

  # Active Storage service. Defaults to local disk (persisted via the rails_storage volume).
  # Set ACTIVE_STORAGE_SERVICE=amazon (see config/storage.yml) once S3 is provisioned.
  config.active_storage.service = ENV.fetch("ACTIVE_STORAGE_SERVICE", "local").to_sym

  # Rails.cache is Solid Cache, in the main database (config/cache.yml), so every container
  # shares it: rate limits (Rack::Attack) count across all of them.
  config.cache_store = :solid_cache_store

  # Trusted Proxies Configuration for ActionDispatch::RemoteIp
  if ENV["TRUSTED_PROXIES"].present?
    require "ipaddr"
    custom_proxies = ENV["TRUSTED_PROXIES"].split(",").map(&:strip).compact_blank.map { |cidr| IPAddr.new(cidr) }
    config.action_dispatch.trusted_proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES + custom_proxies
  end

  # Active Job adapter (Durable database-backed processing via Solid Queue)
  config.active_job.queue_adapter = :solid_queue

  # Logging
  config.log_tags = [:request_id]
  config.logger = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Log level
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # One JSON line per request (method, path, status, timings, controller#action, request id,
  # client IP and user id), in place of Rails' several text lines. Parameters are not logged. It
  # has its own untagged logger so the line is pure JSON, which means it needs its own health
  # check silencing: the load balancer's /up probe would otherwise log every few seconds.
  config.lograge.enabled = true
  config.lograge.formatter = Lograge::Formatters::Json.new
  config.lograge.logger = ActiveSupport::Logger.new($stdout)
  config.lograge.ignore_actions = ["Rails::HealthController#show"]
  config.lograge.custom_options = ->(event) { event.payload.slice(:request_id, :remote_ip, :user_id) }

  # Silence health check logs
  config.silence_healthcheck_path = "/up"

  # Disable deprecation logging
  config.active_support.report_deprecations = false

  # Mailer URL configuration
  config.action_mailer.default_url_options = {
    host: production_host,
    protocol: ENV.fetch("APP_PROTOCOL", "https"),
  }

  # Production ActionMailer delivery configuration (Resend SMTP or standard SMTP)
  if ENV["MAIL_DELIVERY_METHOD"] == "log"
    # Explicit opt-in only (local smoke tests, demo stores): emails are written to the log, not
    # sent, even when delivery credentials are also set.
    config.action_mailer.delivery_method = :log
  elsif ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
    password = ENV["RESEND_API_KEY"].presence || ENV["SMTP_PASSWORD"].presence
    raise "Email delivery needs a password: set SMTP_PASSWORD (or RESEND_API_KEY)." unless password

    config.action_mailer.delivery_method = :smtp
    config.action_mailer.perform_deliveries = true
    config.action_mailer.smtp_settings = {
      address: ENV.fetch("SMTP_ADDRESS", "smtp.resend.com"),
      port: ENV.fetch("SMTP_PORT", 587).to_i,
      domain: production_host,
      user_name: ENV.fetch("SMTP_USERNAME", "resend"),
      password: password,
      authentication: :plain,
      enable_starttls_auto: true,
    }
  else
    raise "Email delivery is not configured. Set SMTP_ADDRESS (+ SMTP_USERNAME/SMTP_PASSWORD) or " \
          "RESEND_API_KEY. To deliberately log emails instead of sending them, set MAIL_DELIVERY_METHOD=log."
  end
  config.action_mailer.raise_delivery_errors = true

  # URL helpers (important for ActiveStorage / serializers / Blueprinter)
  Rails.application.routes.default_url_options = {
    host: ENV.fetch("APP_HOST", "localhost"),
    protocol: ENV.fetch("APP_PROTOCOL", "https"),
  }

  # I18n fallback
  config.i18n.fallbacks = true

  # Do not dump schema after migrations
  config.active_record.dump_schema_after_migration = false

  # Limit attributes shown in inspect
  config.active_record.attributes_for_inspect = [:id]
end
