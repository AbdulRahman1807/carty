ENV["RAILS_ENV"] ||= "test"

# In test environment, ensure clean AI defaults so ambient development .env does not pollute test workers
if ENV["RAILS_ENV"] == "test"
  ENV["AI_ENABLED"] ||= "true"
  ENV["LLM_PROVIDER"] = "dev"
  ENV["EMBEDDING_PROVIDER"] = "dev"
  ENV.delete("LLM_MODEL")
  ENV.delete("EMBEDDING_MODEL")
  ENV.delete("LLM_API_KEY")
  ENV.delete("EMBEDDING_API_KEY")
  ENV.delete("GROQ_API_KEY")
  ENV.delete("OPENAI_API_KEY")
end

require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"
require_relative "support/fake_razorpay_gateway"
require_relative "support/test_images"
require_relative "support/gst_documents"
require_relative "support/delivered_orders"

# Every test talks to the in-memory FakeRazorpayGateway, never to Razorpay. The real keys
# that docker compose injects from .env are replaced with fake ones; deleting these ENV keys
# in a test makes from_env return nil, exactly like an unconfigured production server.
RAZORPAY_TEST_ENV = {
  "RAZORPAY_KEY_ID" => FakeRazorpayGateway::KEY_ID,
  "RAZORPAY_KEY_SECRET" => FakeRazorpayGateway::KEY_SECRET,
  "RAZORPAY_WEBHOOK_SECRET" => FakeRazorpayGateway::WEBHOOK_SECRET,
}.freeze
RAZORPAY_TEST_ENV.each { |k, v| ENV[k] = v }

class << RazorpayGateway
  # The real implementation, for tests of the ENV handling itself.
  alias_method :real_from_env, :from_env

  def from_env
    return nil if ENV["RAZORPAY_KEY_ID"].blank? || ENV["RAZORPAY_KEY_SECRET"].blank?

    FakeRazorpayGateway.new(key_id: ENV["RAZORPAY_KEY_ID"], key_secret: ENV["RAZORPAY_KEY_SECRET"],
                            webhook_secret: ENV["RAZORPAY_WEBHOOK_SECRET"].presence)
  end
end

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallel_workers =
      if ENV["PARALLEL_WORKERS"].present?
        ENV["PARALLEL_WORKERS"].to_i
      else
        [Concurrent.processor_count, 4].min
      end
    parallelize(workers: parallel_workers) unless parallel_workers == 1

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    # friendly_id's history table has no model of its own name.
    set_fixture_class friendly_id_slugs: FriendlyId::Slug
    fixtures :all

    teardown do
      FakeRazorpayGateway.reset!
      RAZORPAY_TEST_ENV.each { |k, v| ENV[k] = v }
      if defined?(::Ai)
        ENV["AI_ENABLED"] ||= "true"
        ENV["LLM_PROVIDER"] = "dev"
        ENV["EMBEDDING_PROVIDER"] = "dev"
        ::Ai.reset_configuration!
      end
    end

    # Add more helper methods to be used by all tests here...

    # A valid Indian mobile number no fixture uses (fixtures use 98765…) and no other call in
    # this test process returns: random suffixes can land on a fixture's number and fail
    # "Phone number is already in use" now and then.
    PHONE_SEQUENCE = Concurrent::AtomicFixnum.new(0)
    def unique_phone_number
      format("70%08d", PHONE_SEQUENCE.increment)
    end
    # GST contained in a tax-inclusive amount, rounded half-up like GstCalculator.
    def inclusive_gst(amount, rate = 0.18)
      amount = BigDecimal(amount.to_s)
      (amount - (amount / (1 + BigDecimal(rate.to_s))).round(2, BigDecimal::ROUND_HALF_UP)).to_f
    end

    # Mints a token backed by a real UserSession (tokens without a live session are rejected).
    # `exp` / `auth_time` let tests build expired or aged tokens for refresh scenarios.
    def session_token_for(user, exp: nil, auth_time: Time.current.to_i, **claims)
      session, token = UserSession.issue!(user, auth_time: auth_time)
      return token if exp.nil? && claims.empty?

      JsonWebToken.encode(
        { user_id: user.id, org_id: user.org_id, role: user.role, jti: session.jti, auth_time: auth_time.to_i }.merge(claims),
        exp || UserSession.access_ttl_for(user).from_now
      )
    end

    def auth_headers_for(user)
      token = session_token_for(user)
      headers = { "Authorization" => "Bearer #{token}" }
      headers["X-Tenant-Slug"] = user.organization.slug if user&.organization&.slug.present?
      headers
    end
  end
end


module ActionDispatch
  module Integration
    class Session
      alias_method :orig_process, :process

      def process(method, path, **args)
        args[:headers] ||= {}
        has_auth = args[:headers]["Authorization"].present? || args[:headers]["HTTP_AUTHORIZATION"].present?
        is_default_host = host == "www.example.com" || host == "127.0.0.1" || host == "localhost"
        is_session_path = path.to_s.include?("login") || path.to_s.include?("session") || path.to_s.include?("refresh")
        is_preview = args[:headers].key?("X-Preview-Store-Slug") || args[:headers].key?("HTTP_X_PREVIEW_STORE_SLUG") ||
                     args[:headers].key?("X-Preview-Tenant-Slug") || args[:headers].key?("HTTP_X_PREVIEW_TENANT_SLUG") ||
                     (args[:params].is_a?(Hash) && (args[:params][:preview_store_slug].present? || args[:params][:preview_tenant_slug].present?)) ||
                     path.to_s.include?("preview_store_slug") || path.to_s.include?("preview_tenant_slug")
        if !has_auth && is_default_host && !is_session_path && !is_preview &&
           !args[:headers].key?("X-Store-Slug") && !args[:headers].key?("HTTP_X_STORE_SLUG") &&
           !args[:headers].key?("X-Tenant-Slug") && !args[:headers].key?("HTTP_X_TENANT_SLUG")
          unless @disable_default_tenant
            args[:headers]["X-Store-Slug"] = "carty"
            args[:headers]["X-Tenant-Slug"] = "carty"
          end
        end
        orig_process(method, path, **args)
      end
    end
  end

  class IntegrationTest
    def without_tenant(&_block)
      sess = integration_session
      sess.instance_variable_set(:@disable_default_tenant, true)
      yield
    ensure
      sess&.instance_variable_set(:@disable_default_tenant, false)
    end

    def tenant_headers_for(tenant, user = nil)
      slug = tenant.is_a?(Organization) ? tenant.slug : tenant.to_s
      headers = { "X-Tenant-Slug" => slug }
      headers.merge!(auth_headers_for(user)) if user
      headers
    end
  end
end
