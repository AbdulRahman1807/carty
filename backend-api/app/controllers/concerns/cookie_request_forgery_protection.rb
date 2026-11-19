# frozen_string_literal: true

# Cross-site request forgery protection for requests authenticated by the auth cookie (browsers;
# API clients send a bearer token instead, which a forged request can't carry). A cookie is only
# accepted for a state-changing request that demonstrably comes from the store's own pages: the
# browser's Fetch Metadata, the Origin (or Referer) and a JSON or X-Requested-With request all
# have to agree. Used by Authentication#bearer_token.
module CookieRequestForgeryProtection
  extend ActiveSupport::Concern

  private

  def valid_cookie_csrf_context?
    return true if request.get? || request.head? || request.options?

    # 1. Fetch Metadata: If browser sends Sec-Fetch-Site, non-same-origin/site requests are strictly blocked
    sec_fetch_site = request.headers["Sec-Fetch-Site"]
    if sec_fetch_site.present? && %w[same-origin same-site none].exclude?(sec_fetch_site)
      return false
    end

    # 2. Origin/Referer verification:
    # Sibling subdomains send Sec-Fetch-Site: 'same-site', but an untrusted sibling subdomain
    # (e.g. attacker.cartyshop.store) must NEVER be permitted to perform cookie-authenticated mutations.
    origin = request.headers["Origin"].presence
    if origin.present?
      return false unless trusted_origin?(origin)
    elsif (referer = request.headers["Referer"].presence)
      begin
        ref_uri = URI.parse(referer)
        ref_origin = "#{ref_uri.scheme}://#{ref_uri.host}#{":#{ref_uri.port}" if ref_uri.port && [80, 443].exclude?(ref_uri.port)}"
        return false unless trusted_origin?(ref_origin)
      rescue URI::InvalidURIError
        return false
      end
    else
      # If neither Origin nor Referer is present, only permit if browser's Sec-Fetch-Site explicitly confirms same-origin
      return false unless sec_fetch_site == "same-origin"
    end

    # 3. Enforce custom header or json content type to block cross-origin HTML form submissions
    has_custom_header = request.headers["X-Requested-With"].present? ||
                         request.content_type.to_s.include?("application/json")
    has_custom_header
  end

  def trusted_origin?(candidate_origin)
    return false if candidate_origin.blank? || candidate_origin == "null"

    allowed = if Rails.env.production?
                ENV.fetch("ALLOWED_ORIGINS", "").split(",").map(&:strip).reject(&:empty?)
    else
                ENV.fetch("ALLOWED_ORIGINS", "http://localhost:5173,http://127.0.0.1:5173,http://localhost:3000")
                   .split(",").map(&:strip).reject(&:empty?)
    end

    # Check exact match with request base_url or explicit allowed origins
    return true if candidate_origin == request.base_url
    return true if allowed.include?(candidate_origin)

    # Check host match with request host (ignoring scheme/port for internal proxies)
    begin
      parsed = URI.parse(candidate_origin)
      return true if parsed.host.present? && parsed.host.downcase == request.host.downcase
    rescue URI::InvalidURIError
      return false
    end

    false
  end
end
