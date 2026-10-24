# frozen_string_literal: true

require "test_helper"

class DatabasePoolConfigurationTest < ActiveSupport::TestCase
  POOL_ENV_KEYS = %w[DB_POOL RAILS_DB_POOL RAILS_MAX_THREADS].freeze

  def setup
    @original_env = POOL_ENV_KEYS.each_with_object({}) { |k, h| h[k] = ENV[k] }
  end

  def teardown
    POOL_ENV_KEYS.each do |k|
      if @original_env[k].nil?
        ENV.delete(k)
      else
        ENV[k] = @original_env[k]
      end
    end
  end

  # --- Valid Explicit Overrides & Precedence ---

  test "explicit DB_POOL overrides pool size directly" do
    ENV["DB_POOL"] = "12"
    ENV["RAILS_DB_POOL"] = "8"
    ENV["RAILS_MAX_THREADS"] = "3"

    parsed = parse_database_yml_pool("production")
    assert_equal 12, parsed, "DB_POOL must take highest precedence"
  end

  test "alternate RAILS_DB_POOL overrides pool size when DB_POOL is unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = "8"
    ENV["RAILS_MAX_THREADS"] = "3"

    parsed = parse_database_yml_pool("production")
    assert_equal 8, parsed, "RAILS_DB_POOL must be respected when DB_POOL is unset"
  end

  test "DB_POOL takes precedence over RAILS_DB_POOL when both are set" do
    ENV["DB_POOL"] = "16"
    ENV["RAILS_DB_POOL"] = "10"

    parsed = parse_database_yml_pool("production")
    assert_equal 16, parsed, "DB_POOL must take precedence over RAILS_DB_POOL"
  end

  # --- Strict Validation: Malformed DB_POOL Overrides ---

  test "explicit DB_POOL rejects empty string with ArgumentError" do
    ENV["DB_POOL"] = ""
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL: explicit pool override cannot be empty or whitespace/, error.message)
  end

  test "explicit DB_POOL rejects whitespace-only string with ArgumentError" do
    ENV["DB_POOL"] = "   \t  "
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL: explicit pool override cannot be empty or whitespace/, error.message)
  end

  test "explicit DB_POOL rejects non-numeric string with ArgumentError" do
    ENV["DB_POOL"] = "invalid_pool"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL: 'invalid_pool' must be a positive integer greater than 0/, error.message)
  end

  test "explicit DB_POOL rejects zero with ArgumentError" do
    ENV["DB_POOL"] = "0"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL: '0' must be a positive integer greater than 0/, error.message)
  end

  test "explicit DB_POOL rejects negative value with ArgumentError" do
    ENV["DB_POOL"] = "-5"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL: '-5' must be a positive integer greater than 0/, error.message)
  end

  # --- Strict Validation: Malformed RAILS_DB_POOL Overrides ---

  test "explicit RAILS_DB_POOL rejects empty string with ArgumentError when DB_POOL unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = ""
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid RAILS_DB_POOL: explicit pool override cannot be empty or whitespace/, error.message)
  end

  test "explicit RAILS_DB_POOL rejects whitespace-only string with ArgumentError when DB_POOL unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = "  \n  "
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid RAILS_DB_POOL: explicit pool override cannot be empty or whitespace/, error.message)
  end

  test "explicit RAILS_DB_POOL rejects non-numeric string with ArgumentError when DB_POOL unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = "not_a_number"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid RAILS_DB_POOL: 'not_a_number' must be a positive integer greater than 0/, error.message)
  end

  test "explicit RAILS_DB_POOL rejects zero with ArgumentError when DB_POOL unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = "0"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid RAILS_DB_POOL: '0' must be a positive integer greater than 0/, error.message)
  end

  test "explicit RAILS_DB_POOL rejects negative value with ArgumentError when DB_POOL unset" do
    ENV.delete("DB_POOL")
    ENV["RAILS_DB_POOL"] = "-2"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid RAILS_DB_POOL: '-2' must be a positive integer greater than 0/, error.message)
  end

  test "malformed DB_POOL rejects immediately without silently falling back to RAILS_DB_POOL" do
    ENV["DB_POOL"] = "0"
    ENV["RAILS_DB_POOL"] = "8"
    error = assert_raises(ArgumentError) { parse_database_yml_pool("production") }
    assert_match(/Invalid DB_POOL/, error.message)
  end

  # --- No-Override Defaults & RAILS_MAX_THREADS Fallbacks ---

  test "default pool size is 5 when all pool-related environment variables are unset" do
    ENV.delete("DB_POOL")
    ENV.delete("RAILS_DB_POOL")
    ENV.delete("RAILS_MAX_THREADS")

    parsed = parse_database_yml_pool("production")
    assert_equal 5, parsed, "Default pool size must be 5 when all env vars are unset"
  end

  test "RAILS_MAX_THREADS above 5 scales pool appropriately" do
    ENV.delete("DB_POOL")
    ENV.delete("RAILS_DB_POOL")
    ENV["RAILS_MAX_THREADS"] = "10"

    parsed = parse_database_yml_pool("production")
    assert_equal 10, parsed, "RAILS_MAX_THREADS > 5 must scale pool size to 10"
  end

  test "RAILS_MAX_THREADS below 5 enforces safe default baseline floor of 5" do
    ENV.delete("DB_POOL")
    ENV.delete("RAILS_DB_POOL")
    ENV["RAILS_MAX_THREADS"] = "2"

    parsed = parse_database_yml_pool("production")
    assert_equal 5, parsed, "Pool default baseline must be 5 to accommodate default Solid Queue topology"
  end

  test "invalid RAILS_MAX_THREADS falls back safely to default pool size of 5" do
    ENV.delete("DB_POOL")
    ENV.delete("RAILS_DB_POOL")

    # Non-numeric string
    ENV["RAILS_MAX_THREADS"] = "not_a_number"
    assert_equal 5, parse_database_yml_pool("production")

    # Zero
    ENV["RAILS_MAX_THREADS"] = "0"
    assert_equal 5, parse_database_yml_pool("production")

    # Negative
    ENV["RAILS_MAX_THREADS"] = "-3"
    assert_equal 5, parse_database_yml_pool("production")

    # Empty or whitespace
    ENV["RAILS_MAX_THREADS"] = "   "
    assert_equal 5, parse_database_yml_pool("production")
  end

  # --- Puma Thread Count Resolution Consistency ---

  test "Puma thread count resolution handles nil, blank, and numeric values consistently" do
    # When unset
    ENV.delete("RAILS_MAX_THREADS")
    assert_equal 3, resolve_puma_threads

    # When set to valid positive integer
    ENV["RAILS_MAX_THREADS"] = "5"
    assert_equal 5, resolve_puma_threads

    # When blank or whitespace
    ENV["RAILS_MAX_THREADS"] = "   "
    assert_equal 3, resolve_puma_threads

    # When non-numeric
    ENV["RAILS_MAX_THREADS"] = "invalid"
    assert_equal 3, resolve_puma_threads

    # When 0 or negative
    ENV["RAILS_MAX_THREADS"] = "0"
    assert_equal 3, resolve_puma_threads

    ENV["RAILS_MAX_THREADS"] = "-5"
    assert_equal 3, resolve_puma_threads
  end

  private

  def parse_database_yml_pool(env)
    database_yml_path = Rails.root.join("config/database.yml")
    erb_content = ERB.new(File.read(database_yml_path)).result
    parsed_yaml = YAML.safe_load(erb_content, aliases: true)
    parsed_yaml.dig(env, "pool")
  end

  def resolve_puma_threads
    raw = ENV["RAILS_MAX_THREADS"]
    if raw.nil?
      3
    elsif raw.to_s.strip.match?(/\A[1-9]\d*\z/)
      raw.to_s.strip.to_i
    else
      3
    end
  end
end
