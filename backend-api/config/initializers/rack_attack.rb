# config/initializers/rack_attack.rb
class Rack::Attack
  # In test environment, keep disabled by default unless explicitly enabled for rate-limit tests
  if Rails.env.test?
    Rack::Attack.enabled = false
  end

  # The documented way to key on the client's address behind our proxy: ActionDispatch::RemoteIp
  # has already read X-Forwarded-For past the trusted proxies (TRUSTED_PROXIES) by this point.
  class Request < ::Rack::Request
    def remote_ip
      (env["action_dispatch.remote_ip"] || ip).to_s
    end

    # Rails routes /login.json to the same action as /login, so limits ignore a format suffix.
    def route_path
      path.sub(/\.[a-z0-9]+\z/i, "")
    end
  end

  # Counts live in Rails.cache: Solid Cache in production, shared by every container.
  Rack::Attack.cache.store = Rails.cache

  # Helper to safely extract normalized email from JSON or Form request body
  def self.extract_email(req)
    email = nil
    if req.content_type&.include?("application/json")
      body = req.body.read
      req.body.rewind
      data = JSON.parse(body) rescue {}
      email = data.dig("user", "email_address") || data["email_address"] || data["email"]
    elsif req.POST.present?
      email = req.POST.dig("user", "email_address") || req.POST["email_address"] || req.POST["email"]
    end
    email.to_s.strip.downcase.presence
  rescue StandardError
    nil
  end

  # The request's JSON or form body as a hash ({} when it can't be read).
  def self.body_params(req)
    if req.content_type&.include?("application/json")
      body = req.body.read
      req.body.rewind
      parsed = JSON.parse(body)
      parsed.is_a?(Hash) ? parsed : {}
    else
      req.POST
    end
  rescue StandardError
    {}
  end

  # The account a sign-in names, read and normalized as SessionsController#authenticate_user does:
  # the storefront sends `identifier` (an email or a phone number).
  def self.extract_login_identifier(req)
    data = body_params(req)
    value = (data["identifier"] || data["email_address"] || data["email"] || data["phone"]).to_s.strip
    return nil if value.empty?

    value.include?("@") ? value.downcase : PhoneNumber.normalize(value).presence || value.downcase
  end

  # The code a preview tries, wherever OrdersController#preview would read it from.
  def self.coupon_code_in(req)
    data = body_params(req)
    nested = data["order"].is_a?(Hash) ? data["order"]["coupon_code"] : nil
    req.GET["coupon_code"].presence || req.GET.dig("order", "coupon_code").presence || data["coupon_code"].presence || nested
  rescue StandardError
    nil
  end

  # The order number a guest order lookup asks about, normalized as OrdersController#lookup does.
  def self.extract_order_number(req)
    number = if req.content_type&.include?("application/json")
      body = req.body.read
      req.body.rewind
      (JSON.parse(body) rescue {})["order_number"]
    else
      req.POST["order_number"]
    end
    number.to_s.strip.delete_prefix("#").upcase.presence
  rescue StandardError
    nil
  end

  ### 1. Authentication Throttles ###

  # Throttle POST /api/v1/login by IP
  throttle("login/ip", limit: ENV.fetch("RATE_LIMIT_LOGIN_IP", 10).to_i, period: ENV.fetch("RATE_LIMIT_LOGIN_PERIOD", 60).to_i.seconds) do |req|
    if req.route_path == "/api/v1/login" && req.post?
      req.remote_ip
    end
  end

  # Throttle POST /api/v1/login by Account (normalized email or phone)
  # Prevents brute-forcing a single user account across multiple IPs
  throttle("login/account", limit: ENV.fetch("RATE_LIMIT_LOGIN_ACCOUNT", 5).to_i, period: ENV.fetch("RATE_LIMIT_LOGIN_PERIOD", 60).to_i.seconds) do |req|
    if req.route_path == "/api/v1/login" && req.post?
      extract_login_identifier(req)
    end
  end

  # Throttle POST /api/v1/signup by IP
  throttle("signup/ip", limit: ENV.fetch("RATE_LIMIT_SIGNUP_IP", 5).to_i, period: ENV.fetch("RATE_LIMIT_SIGNUP_PERIOD", 60).to_i.seconds) do |req|
    if req.route_path == "/api/v1/signup" && req.post?
      req.remote_ip
    end
  end


  # Verification emails, per IP: each resend sends an email, and verify takes a token guess.
  throttle("email_verification/ip", limit: ENV.fetch("RATE_LIMIT_EMAIL_VERIFICATION_IP", 5).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path.in?(["/api/v1/email_verification/resend", "/api/v1/email_verification/verify"])
  end

  # Throttle POST /api/v1/passwords by IP (Password Reset)
  throttle("passwords/ip", limit: ENV.fetch("RATE_LIMIT_PASSWORD_RESET_IP", 5).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/passwords" && req.post?
      req.remote_ip
    end
  end

  # Throttle POST /api/v1/passwords by Account (Password Reset)
  throttle("passwords/account", limit: ENV.fetch("RATE_LIMIT_PASSWORD_RESET_ACCOUNT", 3).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/passwords" && req.post?
      extract_email(req)
    end
  end

  # Throttle team invitation links by IP (the token is the only secret, so limit guessing)
  throttle("team_invitations/ip", limit: ENV.fetch("RATE_LIMIT_TEAM_INVITATION_IP", 10).to_i, period: 60.seconds) do |req|
    if req.route_path.start_with?("/api/v1/team_invitations/")
      req.remote_ip
    end
  end

  # Guest order lookup (order number + the email or phone used): limit guessing, from one IP and
  # against one order number from anywhere.
  throttle("orders/lookup/ip", limit: ENV.fetch("RATE_LIMIT_ORDER_LOOKUP_IP", 10).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/orders/lookup" && req.post?
      req.remote_ip
    end
  end

  throttle("orders/lookup/order", limit: ENV.fetch("RATE_LIMIT_ORDER_LOOKUP_ORDER", 5).to_i, period: 600.seconds) do |req|
    if req.route_path == "/api/v1/orders/lookup" && req.post?
      extract_order_number(req)
    end
  end

  # Review links: the signed token is the only secret, so limit guessing and bulk posting by IP.
  throttle("order_reviews/ip", limit: ENV.fetch("RATE_LIMIT_ORDER_REVIEWS_IP", 30).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.route_path.start_with?("/api/v1/order_reviews/")
  end

  # Reporting a review: a few a minute per IP is plenty for a shopper, and bounds a script's flagging.
  throttle("review_reports/ip", limit: ENV.fetch("RATE_LIMIT_REVIEW_REPORTS_IP", 10).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path.match?(%r{\A/api/v1/products/\d+/reviews/\d+/report\z})
  end

  # Asking to be told when a size is back: bounded per IP, on top of the per-customer limit on open alerts.
  throttle("stock_alerts/ip", limit: ENV.fetch("RATE_LIMIT_STOCK_ALERTS_IP", 20).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path == "/api/v1/stock_alerts"
  end

  # The address form's suggestions and check: open to guests, and each one is a billed call when
  # a paid provider (Google) is configured. Suggestions are typed (250 ms debounce) and many
  # shoppers can share one IP, so that limit is generous.
  throttle("address/autocomplete/ip", limit: ENV.fetch("RATE_LIMIT_ADDRESS_AUTOCOMPLETE_IP", 60).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.get? && req.route_path == "/api/v1/address_metadata/autocomplete"
  end

  throttle("address/validate/ip", limit: ENV.fetch("RATE_LIMIT_ADDRESS_VALIDATE_IP", 20).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path == "/api/v1/address_metadata/validate"
  end

  # Renewing a session is open to anyone holding a token; a browser needs a few a minute at most.
  throttle("session/refresh/ip", limit: ENV.fetch("RATE_LIMIT_SESSION_REFRESH_IP", 30).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path == "/api/v1/refresh"
  end

  # The requests that check a password or a reset token: changing the password, deleting the
  # account, and setting a new password from an emailed link.
  throttle("credentials/ip", limit: ENV.fetch("RATE_LIMIT_CREDENTIALS_IP", 10).to_i, period: 60.seconds) do |req|
    changes_password = (req.put? || req.patch?) &&
                       (req.route_path == "/api/v1/account/password" || req.route_path.start_with?("/api/v1/passwords/"))
    req.remote_ip if changes_password || (req.delete? && req.route_path == "/api/v1/me")
  end

  # Every preview prices a cart against the database, coupon or not.
  throttle("orders/preview/ip", limit: ENV.fetch("RATE_LIMIT_ORDER_PREVIEW_IP", 60).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path == "/api/v1/orders/preview"
  end

  # Order previews that try a coupon code, per IP: a preview answers whether a code exists, so
  # without a limit a script could guess codes. Previews without a code aren't counted here.
  throttle("coupons/attempt/ip", limit: ENV.fetch("RATE_LIMIT_COUPON_ATTEMPT_IP", 20).to_i, period: 60.seconds) do |req|
    req.remote_ip if req.post? && req.route_path == "/api/v1/orders/preview" && coupon_code_in(req).present?
  end

  ### 2. Payment Throttles ###

  # Throttle order placement by IP. Each order reserves stock for Order::EXPIRES_AFTER, so
  # unthrottled (guest) order creation would let a script hold the whole catalog hostage.
  throttle("orders/create/ip", limit: ENV.fetch("RATE_LIMIT_ORDER_CREATE_IP", 10).to_i, period: ENV.fetch("RATE_LIMIT_ORDER_CREATE_PERIOD", 600).to_i.seconds) do |req|
    if req.route_path == "/api/v1/orders" && req.post?
      req.remote_ip
    end
  end

  # Throttle POST /api/v1/payments/create_order by IP
  # Allows reasonable checkout retries while mitigating flood abuse
  throttle("payments/create_order/ip", limit: ENV.fetch("RATE_LIMIT_PAYMENT_CREATE_IP", 15).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/payments/create_order" && req.post?
      req.remote_ip
    end
  end

  # Throttle POST /api/v1/payments/verify by IP
  throttle("payments/verify/ip", limit: ENV.fetch("RATE_LIMIT_PAYMENT_VERIFY_IP", 15).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/payments/verify" && req.post?
      req.remote_ip
    end
  end

  # Webhook Throttling Policy:
  # Preserves legitimate gateway retries while protecting from unbounded volumetric DDoS.
  # Much higher threshold (120 req/min) so legitimate gateway retries are not throttled.
  throttle("payments/webhook/ip", limit: ENV.fetch("RATE_LIMIT_PAYMENT_WEBHOOK_IP", 120).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/payments/webhook" && req.post?
      req.remote_ip
    end
  end

  ### 3. AI Chat Throttles ###
  # Throttle POST /api/v1/chat by IP to prevent LLM abuse and cost runaway
  throttle("chat/ip", limit: ENV.fetch("RATE_LIMIT_CHAT_IP", 20).to_i, period: 60.seconds) do |req|
    if req.route_path == "/api/v1/chat" && req.post?
      req.remote_ip
    end
  end

  # A cap on AI chat requests across the whole store each day, so traffic from many IPs can't run
  # up the AI provider's bill. Read per request, so changing it needs no restart.
  throttle("chat/global/day", limit: ->(_req) { ENV.fetch("AI_CHAT_DAILY_LIMIT", 2000).to_i }, period: 1.day) do |req|
    "store" if req.route_path == "/api/v1/chat" && req.post?
  end

  ### 4. Custom 429 Too Many Requests Responder ###
  self.throttled_responder = lambda do |request|
    match_data = request.env["rack.attack.match_data"] || {}
    now = match_data[:epoch_time] || Time.now.to_i
    period = match_data[:period] || 60
    limit = match_data[:limit]
    retry_after = [period - (now % period), 1].max

    headers = {
      "Content-Type" => "application/json; charset=utf-8",
      "Retry-After" => retry_after.to_s,
      "X-RateLimit-Limit" => limit.to_s,
      "X-RateLimit-Remaining" => "0",
      "X-RateLimit-Reset" => (now + retry_after).to_s,
    }

    body = {
      error: {
        code: "rate_limit_exceeded",
        message: "Too many requests. Please try again later.",
      },
    }.to_json

    [429, headers, [body]]
  end
end
