# frozen_string_literal: true

# Ensure production environment fails safely on boot if JWT_SECRET_KEY is missing or weak.
Rails.application.config.after_initialize do
  if Rails.env.production?
    JsonWebToken.secret_key
  end
end
