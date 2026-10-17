# app/services/json_web_token.rb
class JsonWebToken
  def self.secret_key
    if Rails.env.production? && ENV["JWT_SECRET_KEY"].blank?
      raise "JWT_SECRET_KEY must be configured in production"
    end
    ENV["JWT_SECRET_KEY"] || Rails.application.secret_key_base || "dev_secret_key"
  end

  def self.encode(payload, exp = 24.hours.from_now)
    payload[:exp] = exp.to_i
    JWT.encode(payload, secret_key)
  end

  def self.decode(token)
    decoded = JWT.decode(token, secret_key)[0]
    ActiveSupport::HashWithIndifferentAccess.new(decoded)
  rescue JWT::DecodeError, JWT::ExpiredSignature
    nil
  end

  def self.decode_for_refresh(token)
    decoded = JWT.decode(token, secret_key, false, { verify_expiration: false })[0]
    ActiveSupport::HashWithIndifferentAccess.new(decoded)
  rescue JWT::DecodeError
    nil
  end
end
