# frozen_string_literal: true

require "test_helper"

# F73: one way to create the store owner in production, store:bootstrap_admin. db:seed creates a
# development owner from ADMIN_INITIAL_* and, in production, no account at all, so no admin
# password has to sit in the production .env.
class SeedsTest < ActiveSupport::TestCase
  def with_env(values)
    saved = values.keys.index_with { |key| ENV.fetch(key, nil) }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV.store(key, value) }
    yield
  ensure
    saved.each { |key, value| value.nil? ? ENV.delete(key) : ENV.store(key, value) }
  end

  def run_seeds(env)
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new(env)) do
      capture_io { load Rails.root.join("db/seeds.rb") }
    end
  end

  test "in production db:seed creates no owner, even without ADMIN_INITIAL_* set" do
    with_env("ADMIN_INITIAL_EMAIL" => nil, "ADMIN_INITIAL_PASSWORD" => nil, "ADMIN_INITIAL_PHONE" => nil) do
      assert_no_difference -> { User.where(role: :owner).count } do
        run_seeds("production")
      end
    end
  end

  test "in development db:seed creates the owner from ADMIN_INITIAL_*" do
    with_env("ADMIN_INITIAL_EMAIL" => "dev.owner@example.com", "ADMIN_INITIAL_PASSWORD" => "dev-owner-password", "ADMIN_INITIAL_PHONE" => "9123456780") do
      run_seeds("development")
    end
    owner = User.find_by!(email_address: "dev.owner@example.com")
    assert owner.owner?
    assert owner.authenticate("dev-owner-password")
  end
end
