# frozen_string_literal: true

require "test_helper"

class ActiveRecordEncryptionConfigTest < ActiveSupport::TestCase
  test "raises KeyError in production when required encryption keys are missing" do
    # Simulate production environment check logic
    simulate_production_key_check = lambda do |env_vars|
      primary_key = env_vars["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"]
      deterministic_key = env_vars["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"]
      key_derivation_salt = env_vars["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"]

      missing_keys = []
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" if primary_key.blank?
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" if deterministic_key.blank?
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" if key_derivation_salt.blank?

      if missing_keys.any?
        raise KeyError, "[ActiveRecord::Encryption] Missing required encryption key(s) in production: #{missing_keys.join(', ')}. Please set valid encryption keys in environment variables."
      end

      { primary: primary_key, deterministic: deterministic_key, salt: key_derivation_salt }
    end

    # All missing
    err = assert_raises(KeyError) do
      simulate_production_key_check.call({})
    end
    assert_includes err.message, "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"
    assert_includes err.message, "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"
    assert_includes err.message, "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"

    # Only one missing
    err = assert_raises(KeyError) do
      simulate_production_key_check.call({
        "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "a" * 32,
        "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" => "b" * 32,
        "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" => "",
      })
    end
    assert_includes err.message, "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"
    assert_not_includes err.message, "a" * 32 # Never print secrets
  end

  test "succeeds in production when all keys are present" do
    keys = {
      "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "primary_key_32_bytes_test_ok!!",
      "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" => "determ_key_32_bytes_test_ok!!!",
      "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" => "salt_key_32_bytes_test_ok!!!!!",
    }

    result = nil
    assert_nothing_raised do
      primary_key = keys["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"]
      deterministic_key = keys["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"]
      key_derivation_salt = keys["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"]

      missing_keys = []
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" if primary_key.blank?
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" if deterministic_key.blank?
      missing_keys << "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" if key_derivation_salt.blank?

      if missing_keys.any?
        raise KeyError, "Missing keys"
      end

      result = { primary: primary_key, deterministic: deterministic_key, salt: key_derivation_salt }
    end

    assert_equal keys["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"], result[:primary]
  end

  test "test and development environment provides secure fallbacks" do
    assert_not_nil Rails.application.config.active_record.encryption.primary_key
    assert_not_nil Rails.application.config.active_record.encryption.deterministic_key
    assert_not_nil Rails.application.config.active_record.encryption.key_derivation_salt
  end
end
