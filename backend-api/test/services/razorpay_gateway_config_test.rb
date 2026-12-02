# frozen_string_literal: true

require "test_helper"

# Razorpay credentials are deployment configuration: they come only from ENV, never from the
# database or the admin panel, and there are no placeholder keys or canned responses.
class RazorpayGatewayConfigTest < ActiveSupport::TestCase
  def with_env(values)
    values.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  end

  test "reads credentials from the environment" do
    with_env("RAZORPAY_KEY_ID" => "rzp_test_env_key", "RAZORPAY_KEY_SECRET" => "env_secret", "RAZORPAY_WEBHOOK_SECRET" => "env_wh") do
      gw = RazorpayGateway.real_from_env
      assert_instance_of RazorpayGateway, gw
      assert_equal "rzp_test_env_key", gw.key_id
      assert_equal "env_secret", gw.key_secret
      assert_equal "env_wh", gw.webhook_secret
      assert gw.configured?
      assert gw.webhook_configured?
    end
  end

  test "returns nil when keys are missing, in every environment (no placeholder fallback)" do
    with_env("RAZORPAY_KEY_ID" => nil, "RAZORPAY_KEY_SECRET" => nil, "RAZORPAY_WEBHOOK_SECRET" => nil) do
      %w[development test production].each do |env|
        Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new(env)) do
          assert_nil RazorpayGateway.real_from_env, "#{env} must not invent credentials"
        end
      end
    end
    with_env("RAZORPAY_KEY_ID" => "rzp_test_x", "RAZORPAY_KEY_SECRET" => "  ") do
      assert_nil RazorpayGateway.real_from_env, "blank secret counts as missing"
    end
  end

  test "a missing webhook secret leaves payments configured but webhooks unverifiable" do
    with_env("RAZORPAY_KEY_ID" => "rzp_test_x", "RAZORPAY_KEY_SECRET" => "s", "RAZORPAY_WEBHOOK_SECRET" => nil) do
      gw = RazorpayGateway.real_from_env
      assert gw.configured?
      assert_not gw.webhook_configured?
      assert_not gw.verify_webhook_signature(raw_body: "{}", signature: "anything")
    end
  end

  test "mode comes from the key prefix, not the Rails environment" do
    live = RazorpayGateway.new(key_id: "rzp_live_abcd1234", key_secret: "s", webhook_secret: nil)
    test = RazorpayGateway.new(key_id: "rzp_test_abcd1234", key_secret: "s", webhook_secret: nil)
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("development")) do
      assert_equal "live", live.mode
    end
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert_equal "test", test.mode
      assert test.test_mode?
    end
    assert_equal "1234", live.key_id_hint
  end

  test "for_store uses the deployment's credentials whatever store is passed" do
    other = Organization.new(name: "Other", slug: "other-#{SecureRandom.hex(3)}")
    assert_equal RazorpayGateway.from_env.key_id, RazorpayGateway.for_store(other).key_id
  end

  test "the database no longer stores payment credentials" do
    assert_not ActiveRecord::Base.connection.table_exists?(:merchant_payment_configs)
    assert_not Organization.reflect_on_association(:merchant_payment_configs)
    assert_not Organization.reflect_on_association(:active_payment_config)
  end

  test "RAZORPAY_API_BASE points the gateway at a stand-in, except in production" do
    gateway = RazorpayGateway.new(key_id: "rzp_test_x", key_secret: "s", webhook_secret: nil)
    previous = ENV["RAZORPAY_API_BASE"]
    ENV["RAZORPAY_API_BASE"] = "http://localhost:4010/v1"

    assert_equal "http://localhost:4010/v1", gateway.api_base
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert_equal "https://api.razorpay.com/v1", gateway.api_base
    end
  ensure
    previous.nil? ? ENV.delete("RAZORPAY_API_BASE") : ENV["RAZORPAY_API_BASE"] = previous
  end
end
