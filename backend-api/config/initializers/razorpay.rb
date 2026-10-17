# config/initializers/razorpay.rb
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
