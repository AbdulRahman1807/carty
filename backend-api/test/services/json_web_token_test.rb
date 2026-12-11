# test/services/json_web_token_test.rb
require "test_helper"

class JsonWebTokenTest < ActiveSupport::TestCase
  setup do
    @payload = { user_id: 42, role: "customer" }
    @secret_key = JsonWebToken.secret_key
  end

  test "encodes and decodes a valid token" do
    token = JsonWebToken.encode(@payload)
    decoded = JsonWebToken.decode(token)

    assert_not_nil decoded
    assert_equal 42, decoded[:user_id]
    assert_equal "customer", decoded[:role]
    assert decoded[:exp].present?
  end

  test "decode returns nil for expired tokens" do
    token = JsonWebToken.encode(@payload, 1.hour.ago)
    assert_nil JsonWebToken.decode(token)
  end

  test "decode returns nil for invalidly signed or forged tokens" do
    forged_token = JWT.encode(@payload, "attacker_bogus_key", "HS256")
    assert_nil JsonWebToken.decode(forged_token)
  end

  test "decode returns nil for malformed tokens" do
    assert_nil JsonWebToken.decode("invalid.token.structure")
    assert_nil JsonWebToken.decode("")
    assert_nil JsonWebToken.decode(nil)
  end

  test "decode returns nil for algorithm none tokens" do
    none_token = JWT.encode(@payload, nil, "none")
    assert_nil JsonWebToken.decode(none_token)
  end

  test "decode_for_refresh decodes legitimately signed expired tokens within grace period" do
    token = JsonWebToken.encode(@payload, 1.hour.ago)
    decoded = JsonWebToken.decode_for_refresh(token)

    assert_not_nil decoded
    assert_equal 42, decoded[:user_id]
    assert_equal "customer", decoded[:role]
  end

  test "decode_for_refresh accepts unexpired tokens" do
    token = JsonWebToken.encode(@payload, 2.hours.from_now)
    decoded = JsonWebToken.decode_for_refresh(token)

    assert_not_nil decoded
    assert_equal 42, decoded[:user_id]
  end

  test "decode_for_refresh returns nil for tokens expired beyond max grace period" do
    excessively_old_token = JsonWebToken.encode(@payload, 8.days.ago)
    assert_nil JsonWebToken.decode_for_refresh(excessively_old_token)
  end

  test "decode_for_refresh returns nil when exp claim is missing" do
    token_without_exp = JWT.encode({ user_id: 42 }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode_for_refresh(token_without_exp)
  end

  test "decode_for_refresh strictly rejects invalidly signed or forged tokens" do
    forged_token = JWT.encode({ user_id: 1, role: "admin" }, "attacker_bogus_key", "HS256")
    assert_nil JsonWebToken.decode_for_refresh(forged_token)
  end

  test "decode_for_refresh strictly rejects algorithm none tokens" do
    none_token = JWT.encode({ user_id: 1, role: "admin" }, nil, "none")
    assert_nil JsonWebToken.decode_for_refresh(none_token)
  end

  test "secret_key raises in production if JWT_SECRET_KEY is blank" do
    original_env = Rails.env
    original_key = ENV["JWT_SECRET_KEY"]

    begin
      Rails.env = "production"
      ENV["JWT_SECRET_KEY"] = ""

      err = assert_raises(RuntimeError) do
        JsonWebToken.secret_key
      end
      assert_includes err.message, "must be configured in production"
    ensure
      Rails.env = original_env
      ENV["JWT_SECRET_KEY"] = original_key
    end
  end

  test "secret_key raises in production if JWT_SECRET_KEY is a weak or placeholder value" do
    original_env = Rails.env
    original_key = ENV["JWT_SECRET_KEY"]

    begin
      Rails.env = "production"
      ["secret", "password", "dev_secret_key", "dev_jwt_secret_key_replace_with_secure_random_in_production"].each do |weak_val|
        ENV["JWT_SECRET_KEY"] = weak_val

        err = assert_raises(RuntimeError) do
          JsonWebToken.secret_key
        end
        assert_includes err.message, "must not use a known weak or placeholder value"
      end
    ensure
      Rails.env = original_env
      ENV["JWT_SECRET_KEY"] = original_key
    end
  end

  test "secret_key raises in production if JWT_SECRET_KEY is shorter than 32 bytes" do
    original_env = Rails.env
    original_key = ENV["JWT_SECRET_KEY"]

    begin
      Rails.env = "production"
      ENV["JWT_SECRET_KEY"] = "short_key_only_24_bytes!"

      err = assert_raises(RuntimeError) do
        JsonWebToken.secret_key
      end
      assert_includes err.message, "must be at least 32 bytes"
    ensure
      Rails.env = original_env
      ENV["JWT_SECRET_KEY"] = original_key
    end
  end

  test "secret_key succeeds in production when given a strong key of at least 32 bytes" do
    original_env = Rails.env
    original_key = ENV["JWT_SECRET_KEY"]
    strong_key = "a_super_secure_random_key_that_exceeds_32_bytes_length!"

    begin
      Rails.env = "production"
      ENV["JWT_SECRET_KEY"] = strong_key

      assert_equal strong_key, JsonWebToken.secret_key
    ensure
      Rails.env = original_env
      ENV["JWT_SECRET_KEY"] = original_key
    end
  end

  # -------------------------------------------------------------
  # auth_time Validation Regression Tests
  # -------------------------------------------------------------
  test "decode returns nil when auth_time claim is missing" do
    token = JWT.encode({ user_id: 42, exp: 1.hour.from_now.to_i }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode(token)
  end

  test "decode returns nil when auth_time claim is malformed" do
    ["invalid_timestamp", true, false, 123.456, [12345], { time: 123 }].each do |bad_val|
      token = JWT.encode({ user_id: 42, exp: 1.hour.from_now.to_i, auth_time: bad_val }, JsonWebToken.secret_key, "HS256")
      assert_nil JsonWebToken.decode(token), "Expected nil for malformed auth_time: #{bad_val.inspect}"
    end
  end

  test "decode returns nil when auth_time claim is negative or zero" do
    [0, -1, -999999].each do |non_positive|
      token = JWT.encode({ user_id: 42, exp: 1.hour.from_now.to_i, auth_time: non_positive }, JsonWebToken.secret_key, "HS256")
      assert_nil JsonWebToken.decode(token), "Expected nil for non-positive auth_time: #{non_positive}"
    end
  end

  test "decode returns nil when auth_time claim is in the future" do
    future_time = 1.hour.from_now.to_i
    token = JWT.encode({ user_id: 42, exp: 2.hours.from_now.to_i, auth_time: future_time }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode(token)
  end

  # The server that signed the token and the one reading it may disagree on the time by a moment
  # (a container clock stepped back under load): a sign-in time just ahead of now is that, not forgery.
  test "a sign-in time a second in the future is allowed as clock skew; one past the leeway is not" do
    freeze_time do
      now = Time.current.to_i
      token_at = ->(auth_time, exp: 1.hour.from_now) { JWT.encode({ user_id: 42, exp: exp.to_i, auth_time: auth_time }, JsonWebToken.secret_key, "HS256") }

      assert_equal now + 1, JsonWebToken.decode(token_at.call(now + 1))&.dig(:auth_time)
      assert_equal now + 1, JsonWebToken.decode_for_refresh(token_at.call(now + 1, exp: 1.hour.ago))&.dig(:auth_time)
      assert_not_nil JsonWebToken.decode(token_at.call(now + JsonWebToken::CLOCK_SKEW_LEEWAY.to_i))

      [now + JsonWebToken::CLOCK_SKEW_LEEWAY.to_i + 1, now + 1.hour.to_i].each do |too_far|
        assert_nil JsonWebToken.decode(token_at.call(too_far)), "auth_time #{too_far - now} s ahead"
        assert_nil JsonWebToken.decode_for_refresh(token_at.call(too_far, exp: 1.hour.ago)), "refresh, #{too_far - now} s ahead"
      end
    end
  end

  test "decode returns nil when auth_time is beyond 90-day MAX_SESSION_LIFETIME boundary" do
    expired_session_time = (JsonWebToken::MAX_SESSION_LIFETIME + 1.minute).ago.to_i
    token = JWT.encode({ user_id: 42, exp: 1.hour.from_now.to_i, auth_time: expired_session_time }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode(token)
  end

  test "decode succeeds when auth_time is within 90-day session lifetime" do
    valid_auth_time = 89.days.ago.to_i
    token = JWT.encode({ user_id: 42, exp: 1.hour.from_now.to_i, auth_time: valid_auth_time }, JsonWebToken.secret_key, "HS256")
    decoded = JsonWebToken.decode(token)
    assert_not_nil decoded
    assert_equal 42, decoded[:user_id]
    assert_equal valid_auth_time, decoded[:auth_time]
  end

  test "decode_for_refresh returns nil when auth_time is missing, malformed, negative, or in the future" do
    missing_token = JWT.encode({ user_id: 42, exp: 1.hour.ago.to_i }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode_for_refresh(missing_token)

    malformed_token = JWT.encode({ user_id: 42, exp: 1.hour.ago.to_i, auth_time: "invalid" }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode_for_refresh(malformed_token)

    negative_token = JWT.encode({ user_id: 42, exp: 1.hour.ago.to_i, auth_time: -1 }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode_for_refresh(negative_token)

    future_token = JWT.encode({ user_id: 42, exp: 1.hour.ago.to_i, auth_time: 1.day.from_now.to_i }, JsonWebToken.secret_key, "HS256")
    assert_nil JsonWebToken.decode_for_refresh(future_token)
  end
end
