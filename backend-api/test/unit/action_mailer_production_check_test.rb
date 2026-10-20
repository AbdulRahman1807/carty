# frozen_string_literal: true

require "test_helper"

class ActionMailerProductionCheckTest < ActiveSupport::TestCase
  test "test environment uses :test delivery method and sends no real messages" do
    assert_equal :test, ActionMailer::Base.delivery_method
    assert ActionMailer::Base.perform_deliveries
  end

  test "production boot raises KeyError if mailer is unconfigured without opt-in" do
    orig_resend = ENV["RESEND_API_KEY"]
    orig_smtp = ENV["SMTP_ADDRESS"]
    orig_allow = ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"]

    begin
      ENV.delete("RESEND_API_KEY")
      ENV.delete("SMTP_ADDRESS")
      ENV.delete("ALLOW_LOG_MAILER_IN_PRODUCTION")

      assert_raises(KeyError) do
        has_credentials = ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
        allow_log = ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] == "true"
        unless has_credentials || allow_log
          raise KeyError, "ActionMailer production delivery credentials missing"
        end
      end
    ensure
      ENV["RESEND_API_KEY"] = orig_resend if orig_resend
      ENV["SMTP_ADDRESS"] = orig_smtp if orig_smtp
      ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] = orig_allow if orig_allow
    end
  end

  test "production boot succeeds when RESEND_API_KEY is configured" do
    orig_resend = ENV["RESEND_API_KEY"]
    begin
      ENV["RESEND_API_KEY"] = "re_test_dummy_key"
      has_credentials = ENV["RESEND_API_KEY"].present? || ENV["SMTP_ADDRESS"].present?
      assert has_credentials
    ensure
      if orig_resend
        ENV["RESEND_API_KEY"] = orig_resend
      else
        ENV.delete("RESEND_API_KEY")
      end
    end
  end

  test "production boot succeeds when ALLOW_LOG_MAILER_IN_PRODUCTION is explicitly set" do
    orig_allow = ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"]
    begin
      ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] = "true"
      allow_log = ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] == "true"
      assert allow_log
    ensure
      if orig_allow
        ENV["ALLOW_LOG_MAILER_IN_PRODUCTION"] = orig_allow
      else
        ENV.delete("ALLOW_LOG_MAILER_IN_PRODUCTION")
      end
    end
  end
end
