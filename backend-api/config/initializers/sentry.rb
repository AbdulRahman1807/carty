# frozen_string_literal: true

# Error reporting. Off unless SENTRY_DSN is set, and always off in tests (so a DSN in .env never
# sends test failures).
# The DSN can point at sentry.io or at a self-hosted, Sentry-compatible server such as GlitchTip.
#
# What is sent: the exception, its backtrace, the request method and URL path (no query string),
# and request headers with anything sensitive (Authorization, cookies, IP addresses) filtered out.
# No request bodies, cookies, query strings or user details (send_default_pii stays off), and no
# performance tracing. Failed background jobs (Solid Queue) are reported by sentry-rails, and so is
# anything passed to Rails.error.report.
module SentryReporting
  # Paths that carry a one-time token (password reset, team invitation, review request link).
  TOKEN_IN_PATH = %r{/(passwords|team_invitations|order_reviews)/[^/?#]+}

  def self.scrub(event)
    request = event.request
    return event unless request

    request.query_string = nil
    request.url = request.url.sub(/\?.*\z/m, "").gsub(TOKEN_IN_PATH, '/\1/[Filtered]') if request.url
    event
  end
end

if ENV["SENTRY_DSN"].present? && !Rails.env.test?
  Sentry.init do |config|
    config.dsn = ENV["SENTRY_DSN"]
    config.environment = ENV.fetch("SENTRY_ENVIRONMENT", Rails.env)
    config.release = ENV["SENTRY_RELEASE"].presence
    config.send_default_pii = false
    # Errors that code rescues and passes to Rails.error.report (handled: true) are sent too.
    config.rails.register_error_subscriber = true
    config.before_send = ->(event, _hint) { SentryReporting.scrub(event) }
  end
end
