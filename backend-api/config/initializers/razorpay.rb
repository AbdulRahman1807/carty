# config/initializers/razorpay.rb
require "razorpay"

# Ensure Razorpay::Entity responds to .to_h for serialization and JSON responses
module Razorpay
  class Entity
    def to_h
      attributes
    end
  end
end

# Load local development/test environment variables from .env if present and not already defined
if !Rails.env.production? && File.exist?(Rails.root.join(".env"))
  File.foreach(Rails.root.join(".env")) do |line|
    line = line.strip
    next if line.empty? || line.start_with?("#")
    key, val = line.split("=", 2)
    next unless key && val
    val = val.strip.sub(/\A['"](.*)['"]\z/m, '\1')
    ENV[key.strip] ||= val
  end
end

key_id = ENV["RAZORPAY_KEY_ID"]
key_secret = ENV["RAZORPAY_KEY_SECRET"]

if Rails.env.production?
  if key_id.blank? || key_secret.blank?
    Rails.logger.error("[Razorpay] CRITICAL: RAZORPAY_KEY_ID or RAZORPAY_KEY_SECRET is not configured.")
  end
else
  # Default development/test placeholder if not provided in local .env
  key_id ||= "rzp_test_placeholder_key"
  key_secret ||= "test_placeholder_secret"
end

if key_id.present? && key_secret.present?
  Razorpay.setup(key_id, key_secret)
end
