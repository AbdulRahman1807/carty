# app/controllers/concerns/authentication.rb
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_request!
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :authenticate_request!, **options
    end
  end

  private

  # ---- Core Auth ----

  def authenticate_request!
    authenticate_with_token || render_unauthorized
  end

  def authenticate_with_token
    current_user.present?
  end

  AUTH_COOKIE_NAME = "carty_auth_token"

  # ---- Helpers ----

  def set_auth_cookie(token, expires: 24.hours.from_now)
    cookie_options = {
      value: token,
      httponly: true,
      secure: Rails.env.production?,
      same_site: :lax,
      path: "/",
    }
    cookie_options[:expires] = expires if expires.present?
    cookies[AUTH_COOKIE_NAME] = cookie_options
  end

  def clear_auth_cookie
    cookies.delete(AUTH_COOKIE_NAME, path: "/", same_site: :lax)
    response.headers["Clear-Site-Data"] = '"cookies"'
  end

  def bearer_token
    # 1. Authorization header takes precedence (for mobile apps, CLI, API clients, and explicit tokens)
    auth_header = request.headers["Authorization"]
    if auth_header&.start_with?("Bearer ")
      token = auth_header.split(" ").last
      return token if token.present?
    end

    # 2. HttpOnly cookie fallback (for web browsers: immune to client-side JavaScript theft)
    cookie_token = cookies[AUTH_COOKIE_NAME].presence
    if cookie_token.present?
      # CSRF guard for cookie-authenticated state-changing requests
      return nil unless valid_cookie_csrf_context?
      return cookie_token
    end

    nil
  end

  def valid_cookie_csrf_context?
    return true if request.get? || request.head? || request.options?

    # 1. Fetch Metadata: If browser sends Sec-Fetch-Site, non-same-origin/site requests are strictly blocked
    sec_fetch_site = request.headers["Sec-Fetch-Site"]
    if sec_fetch_site.present? && !%w[same-origin same-site none].include?(sec_fetch_site)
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
        ref_origin = "#{ref_uri.scheme}://#{ref_uri.host}#{":#{ref_uri.port}" if ref_uri.port && ![80, 443].include?(ref_uri.port)}"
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

  def current_user
    Current.user ||= begin
      if (token = bearer_token) && (payload = JsonWebToken.decode(token))
        user = User.find_by(id: payload[:user_id])
        return nil if user.nil? || user.deleted?
        if user.password_changed_at.present? && payload[:auth_time].to_i < user.password_changed_at.to_i
          return nil
        end

        # Token integrity verification:
        # 1. If token claims an organization, it must match user's current org_id
        if payload[:org_id].present? && payload[:org_id].to_i != user.org_id
          return nil
        end

        # 2. If token claims a role, it must match user's current role (prevents privilege retention after role change)
        if payload[:role].present? && payload[:role].to_s != user.role.to_s
          return nil
        end

        # 3. Token must be backed by a live server-side session (revoked on logout / password change)
        session = UserSession.find_active_for(payload)
        return nil unless session

        @current_user_session = session
        user
      end
    end
  end

  def current_user_session
    current_user
    @current_user_session
  end

  # Issues a new server-side session + access token for `user` and sets the auth cookie.
  def start_user_session!(user, auth_time: Time.current.to_i)
    _session, token = UserSession.issue!(user, request: request, auth_time: auth_time)
    set_auth_cookie(token, expires: user.store_team? ? nil : UserSession::CUSTOMER_ACCESS_TTL.from_now)
    token
  end

  def current_store
    Current.store ||= Organization.current_store
  end
  alias_method :current_org, :current_store

  # ---- Errors ----

  def render_unauthorized
    render json: { error: "Authentication required" }, status: :unauthorized
  end
end
