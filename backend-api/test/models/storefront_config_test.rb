# frozen_string_literal: true

require "test_helper"

# StorefrontConfig on its own, without a store record. How a store's saved configuration is
# cleaned, combined with the defaults and read is also covered through Organization in
# OrganizationStorefrontConfigTest.
class StorefrontConfigTest < ActiveSupport::TestCase
  def config(saved, name: "Acme Retail")
    StorefrontConfig.new(saved, organization_name: name)
  end

  test "an empty configuration is the defaults under the store's name" do
    effective = config({}).effective

    assert_equal "Acme Retail", effective["store_name"]
    assert_equal StorefrontConfig::DEFAULTS["colors"], effective["colors"]
    assert_equal "Acme Retail", effective.dig("legal", "legal_entity_name")
  end

  test "the defaults themselves are never changed by reading" do
    effective = config({ "contact" => { "email" => "a@acme.test" } }).effective
    effective["navigation"].clear

    assert_nil StorefrontConfig::DEFAULTS.dig("contact", "email")
    assert_equal 2, StorefrontConfig::DEFAULTS["navigation"].size
  end

  test "a configuration that is not an object reads as empty" do
    [nil, [1], "text"].each { |saved| assert_equal "modern", config(saved).effective["theme"] }
  end

  test "the support email and missing disclosures are read from the saved configuration" do
    saved = { "legal" => { "customer_support_email" => " care@acme.test " } }

    assert_equal "care@acme.test", config(saved).support_email
    assert_equal %w[registered_address grievance_officer_name], config(saved).missing_legal_disclosures
  end

  test "sanitize! cleans the given hash in place" do
    saved = { "tagline" => " <b>Hi</b> ", "legal" => { "gstin" => " 27aapfu0955k1zv ", "customer_support_email" => "CARE@Acme.test" } }

    StorefrontConfig.sanitize!(saved)

    assert_equal({ "tagline" => "Hi", "legal" => { "gstin" => "27AAPFU0955K1ZV", "customer_support_email" => "care@acme.test" } }, saved)
  end

  test "sanitize! ignores anything that is not a hash" do
    assert_nil StorefrontConfig.sanitize!(nil)
    assert_nil StorefrontConfig.sanitize!([" <b>x</b> "])
  end
end
