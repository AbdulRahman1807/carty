# frozen_string_literal: true

# config/initializers/action_mailer_production_check.rb
# Prevents silent delivery failure in production where mail would otherwise only be written to logs.

Rails.application.config.after_initialize do
  if Rails.env.production?
    has_credentials = ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
    allow_log = ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] == "true"

    unless has_credentials || allow_log
      raise KeyError, "ActionMailer production delivery credentials missing. " \
                      "In production, transactional emails (such as merchant email verification) cannot " \
                      "be delivered without configured SMTP or Resend credentials. " \
                      "Set RESEND_API_KEY or SMTP_ADDRESS (and SMTP_PASSWORD) in your environment. " \
                      "To explicitly permit logging emails in non-live staging environments, " \
                      "set ALLOW_LOG_MAILER_IN_PRODUCTION=true."
    end

    if has_credentials && ENV["MAILER_SENDER"].blank?
      raise KeyError, "MAILER_SENDER must be set in production to an address on a domain verified with " \
                      "your mail provider (e.g. orders@shop.example.com)."
    end
  end
end
