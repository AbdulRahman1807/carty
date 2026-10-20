# frozen_string_literal: true

# config/initializers/active_record_encryption.rb
# Configures Rails Active Record Encryption for secure storage of merchant secrets.

Rails.application.configure do
  primary_key = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"]
  deterministic_key = ENV["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"]
  key_derivation_salt = ENV["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"]

  if Rails.env.production?
    missing_keys = []
    missing_keys << "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" if primary_key.blank?
    missing_keys << "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" if deterministic_key.blank?
    missing_keys << "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" if key_derivation_salt.blank?

    if missing_keys.any?
      raise KeyError, "[ActiveRecord::Encryption] Missing required encryption key(s) in production: #{missing_keys.join(', ')}. Please set valid encryption keys in environment variables."
    end
  else
    # Development and test environment fallback keys (32 bytes)
    primary_key ||= "carty_dev_primary_key_32_bytes_ok!"
    deterministic_key ||= "carty_dev_determ_key_32_bytes_ok!"
    key_derivation_salt ||= "carty_dev_salt_key_32_bytes_ok!!"
  end

  config.active_record.encryption.primary_key = primary_key
  config.active_record.encryption.deterministic_key = deterministic_key
  config.active_record.encryption.key_derivation_salt = key_derivation_salt
end
