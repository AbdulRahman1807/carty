ENV["RAILS_ENV"] ||= "test"

# Coverage, when asked for (COVERAGE=1, as CI runs the suite): started before the app loads.
# Parallel workers each record under their own name and SimpleCov merges them at the end, where
# the minimums are checked, so a run of a few files without COVERAGE is never failed for coverage.
if ENV["COVERAGE"]
  require "simplecov"
  SimpleCov.start "rails" do
    command_name "Minitest"
    enable_coverage :branch
    add_group "Services", "app/services"
    # The measured coverage when this was set (93.6% of lines, 76.6% of branches), rounded down.
    minimum_coverage line: 93, branch: 76
  end
end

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

    if ENV["COVERAGE"]
      parallelize_setup { |worker| SimpleCov.command_name("#{SimpleCov.command_name}-#{worker}") }
      # Rails also runs this hook in the parent, with no worker, after the workers end; the parent's
      # result is the merged one SimpleCov reports at exit, so only a worker stores its own here.
      parallelize_teardown { |worker| SimpleCov.result if worker }
    end

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    # friendly_id's history table has no model of its own name.
    set_fixture_class friendly_id_slugs: FriendlyId::Slug
    fixtures :all

    teardown do
      FakeRazorpayGateway.reset!
      # A test that sets shipping rates (ShippingCalculator.free_shipping_threshold = ...) must not
      # change the next test's shipping.
      ShippingCalculator.reset_configuration!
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
      { "Authorization" => "Bearer #{token}" }
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # An unexpected 401 says which sign-in check refused the token, so a one-off failure explains
    # itself (each check mirrors Authentication#user_from_bearer_token).
    def assert_response(type, message = nil)
      super
    rescue Minitest::Assertion => e
      raise unless response&.status == 401 && type.to_s != "unauthorized" && type != 401

      raise Minitest::Assertion, "#{e.message}\n#{unauthorized_diagnosis}"
    end

    private

    def unauthorized_diagnosis # rubocop:disable Metrics/AbcSize -- one line per sign-in check, kept together on purpose
      token = request.headers["Authorization"].to_s.delete_prefix("Bearer ")
      return "401 diagnosis: no bearer token sent" if token.blank?

      payload = JWT.decode(token, nil, false).first.with_indifferent_access
      user = User.find_by(id: payload[:user_id])
      session = UserSession.find_by(jti: payload[:jti])
      now = Time.current
      [
        "401 diagnosis at #{now.iso8601(3)}:",
        "  verified decode: #{JsonWebToken.decode(token) ? 'ok' : 'REFUSED'} (exp #{payload[:exp]}, now #{now.to_i})",
        "  auth_time #{payload[:auth_time]} vs now #{now.to_i}#{payload[:auth_time].to_i > now.to_i ? ' (IN THE FUTURE)' : ''}",
        "  user: #{user ? "role #{user.role}, org #{user.org_id}, deleted #{user.deleted?}, password_changed_at #{user.password_changed_at&.to_i.inspect}" : 'MISSING'}",
        "  claims: role #{payload[:role]}, org #{payload[:org_id]}",
        "  session: #{session ? "revoked_at #{session.revoked_at.inspect}, expires_at #{session.expires_at.iso8601(3)}" : 'MISSING'}",
        "  active session found: #{UserSession.find_active_for(payload).present?}",
      ].join("\n")
    rescue StandardError => diag_error
      "401 diagnosis failed: #{diag_error.class}: #{diag_error.message}"
    end
  end
end
