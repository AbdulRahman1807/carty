# frozen_string_literal: true

require "test_helper"

class OperatingModeSafetyTest < ActiveSupport::TestCase
  setup do
    @orig_key = ENV["RAZORPAY_KEY_ID"]
    @orig_secret = ENV["RAZORPAY_KEY_SECRET"]
    @orig_webhook = ENV["RAZORPAY_WEBHOOK_SECRET"]
  end

  teardown do
    ENV["RAZORPAY_KEY_ID"] = @orig_key
    ENV["RAZORPAY_KEY_SECRET"] = @orig_secret
    ENV["RAZORPAY_WEBHOOK_SECRET"] = @orig_webhook
  end

  test "single-store operates in standalone mode by default" do
    assert_equal "standalone", RazorpayGateway.operating_mode
    assert RazorpayGateway.standalone_mode?
    refute RazorpayGateway.multi_tenant_mode?
  end

  test "resolves standalone credentials from platform environment variables" do
    ENV["RAZORPAY_KEY_ID"] = "rzp_test_env_key"
    ENV["RAZORPAY_KEY_SECRET"] = "env_secret"
    ENV["RAZORPAY_WEBHOOK_SECRET"] = "env_webhook_secret"

    gateway = RazorpayGateway.for_standalone
    assert_equal "rzp_test_env_key", gateway.key_id
    assert_equal "env_secret", gateway.key_secret
    assert_equal "env_webhook_secret", gateway.webhook_secret
  end

  test "active store payment config takes precedence over environment variables" do
    store = Organization.current_store
    config = StorePaymentConfig.rotate!(
      organization: store,
      provider: "razorpay",
      key_id: "rzp_test_db_key_999",
      key_secret: "db_secret_999",
      webhook_secret: "db_wh_999"
    )

    gateway = RazorpayGateway.for_store(store)
    assert_equal "rzp_test_db_key_999", gateway.key_id
    assert_equal "db_secret_999", gateway.key_secret
    assert_equal "db_wh_999", gateway.webhook_secret

    # Verify backward-compatibility alias for_organization
    alias_gw = RazorpayGateway.for_organization(store)
    assert_equal "rzp_test_db_key_999", alias_gw.key_id
  ensure
    config&.destroy
  end

  test "missing credentials in production when creating standalone gateway returns nil safely" do
    ENV.delete("RAZORPAY_KEY_ID")
    ENV.delete("RAZORPAY_KEY_SECRET")
    ENV.delete("RAZORPAY_WEBHOOK_SECRET")

    Rails.stub(:env, ActiveSupport::StringInquirer.new("production")) do
      assert_nil RazorpayGateway.for_standalone
    end
  end

  test "configured? allows placeholder credentials in non-production environments" do
    gateway = RazorpayGateway.new(
      key_id: "rzp_test_placeholder_key",
      key_secret: "test_placeholder_secret",
      webhook_secret: "test_webhook_secret"
    )

    assert gateway.configured?, "Gateway should be configured with placeholder credentials in test environment"
  end

  test "configured? rejects placeholder credentials in production environment" do
    gateway = RazorpayGateway.new(
      key_id: "rzp_test_placeholder_key",
      key_secret: "test_placeholder_secret",
      webhook_secret: "test_webhook_secret"
    )

    Rails.stub(:env, ActiveSupport::StringInquirer.new("production")) do
      refute gateway.configured?, "Gateway must not be considered configured with placeholder credentials in production"
    end
  end

  test "configured? requires both key_id and key_secret" do
    assert_not RazorpayGateway.new(key_id: "", key_secret: "sec", webhook_secret: "wh").configured?
    assert_not RazorpayGateway.new(key_id: "key", key_secret: "", webhook_secret: "wh").configured?
  end
end
