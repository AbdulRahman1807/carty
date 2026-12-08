# app/controllers/concerns/authentication.rb
module Authentication
  extend ActiveSupport::Concern
  include CookieRequestForgeryProtection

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
  private_constant :AUTH_COOKIE_NAME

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

  def current_user
    Current.user ||= user_from_bearer_token
  end

  # The signed-in user the request's token belongs to, or nil if there is no token or it is no
  # longer valid. Sets @current_user_session to the live server-side session behind it.
  def user_from_bearer_token
    token = bearer_token
    payload = token && JsonWebToken.decode(token)
    return nil unless payload

    user = User.find_by(id: payload[:user_id])
    return nil if user.nil? || user.deleted?
    return nil if user.password_changed_at.present? && payload[:auth_time].to_i < user.password_changed_at.to_i

    # Token integrity verification:
    # 1. If token claims an organization, it must match user's current org_id
    return nil if payload[:org_id].present? && payload[:org_id].to_i != user.org_id
    # 2. If token claims a role, it must match user's current role (prevents privilege retention after role change)
    return nil if payload[:role].present? && payload[:role].to_s != user.role.to_s

    # 3. Token must be backed by a live server-side session (revoked on logout / password change)
    session = UserSession.find_active_for(payload)
    return nil unless session

    @current_user_session = session
    user
  end

  def current_user_session
    current_user
    @current_user_session
  end

  # Issues a new server-side session + access token for `user` and sets the auth cookie.
  def start_user_session!(user, auth_time: Time.current.to_i)
    _session, token = UserSession.issue!(user, request: request, auth_time: auth_time)
    set_auth_cookie(token, expires: user.store_team? ? nil : UserSession::CUSTOMER_COOKIE_TTL.from_now)
    token
  end

  # What a sign-in, sign-up or token refresh returns: the access token and who it belongs to.
  def session_payload(user, token)
    {
      token: token,
      user: {
        id: user.id,
        email: user.email_address,
        name: user.name,
        phone_number: user.phone_number,
        role: user.role,
        email_verified: user.email_verified?,
      },
    }
  end

  def current_store
    Current.store ||= Organization.current_store
  end
  alias_method :current_org, :current_store

  # ---- Errors ----

  def render_unauthorized(message = "Authentication required")
    render_error("common.unauthorized", message)
  end
end
