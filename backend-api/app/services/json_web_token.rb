# app/services/json_web_token.rb
class JsonWebToken
  MIN_SECRET_KEY_BYTES = 32
  MAX_REFRESH_GRACE_PERIOD = 7.days
  MAX_SESSION_LIFETIME = 90.days
  # How far ahead of this server's clock a sign-in time may be: the signing server's clock may be
  # a moment ahead (the usual JWT clock-skew allowance). Anything further is refused.
  CLOCK_SKEW_LEEWAY = 5.seconds

  DISALLOWED_SECRETS = %w[
    secret
    secret_key
    changeme
    password
    dev_secret_key
    development_secret
    dev_jwt_secret_key_replace_with_secure_random_in_production
  ].freeze

  def self.secret_key
    key = ENV["JWT_SECRET_KEY"]

    if Rails.env.production?
      if key.blank?
        raise "JWT_SECRET_KEY must be configured in production"
      end

      if DISALLOWED_SECRETS.include?(key.to_s.strip.downcase)
        raise "JWT_SECRET_KEY must not use a known weak or placeholder value in production"
      end

      if key.bytesize < MIN_SECRET_KEY_BYTES
        raise "JWT_SECRET_KEY must be at least #{MIN_SECRET_KEY_BYTES} bytes (256 bits) in production"
      end
    end

    key || Rails.application.secret_key_base || "dev_secret_key"
  end

  def self.encode(payload, exp = 24.hours.from_now)
    payload = ActiveSupport::HashWithIndifferentAccess.new(payload)
    payload[:exp] = payload[:exp].presence&.to_i || exp.to_i
    payload[:auth_time] = Time.current.to_i if payload[:auth_time].nil? && !payload.key?(:auth_time)
    JWT.encode(payload, secret_key)
  end

  def self.decode(token)
    decoded = JWT.decode(token, secret_key, true, { algorithms: ["HS256"] })[0]
    payload = ActiveSupport::HashWithIndifferentAccess.new(decoded)

    return nil unless valid_auth_time?(payload[:auth_time])

    payload
  rescue JWT::DecodeError, JWT::ExpiredSignature
    nil
  end

  def self.decode_for_refresh(token, max_grace_period: MAX_REFRESH_GRACE_PERIOD)
    decoded = JWT.decode(token, secret_key, true, { verify_expiration: false, algorithms: ["HS256"] })[0]
    payload = ActiveSupport::HashWithIndifferentAccess.new(decoded)

    return nil if payload[:exp].blank?
    return nil if Time.current.to_i > (payload[:exp].to_i + max_grace_period.to_i)
    return nil unless valid_auth_time_value?(payload[:auth_time])

    payload
  rescue JWT::DecodeError
    nil
  end

  def self.valid_auth_time_value?(auth_time, now: Time.current.to_i)
    return false if auth_time.nil?

    val =
      case auth_time
      when Integer
        auth_time
      when String
        return false unless auth_time.strip.match?(/\A\d+\z/)

        auth_time.strip.to_i
      else
        return false
      end

    return false if val <= 0
    return false if val > now + CLOCK_SKEW_LEEWAY.to_i

    true
  end

  def self.session_expired?(auth_time, now: Time.current.to_i)
    return true unless valid_auth_time_value?(auth_time, now: now)

    now > (auth_time.to_i + MAX_SESSION_LIFETIME.to_i)
  end

  def self.valid_auth_time?(auth_time, now: Time.current.to_i)
    valid_auth_time_value?(auth_time, now: now) && !session_expired?(auth_time, now: now)
  end
end
