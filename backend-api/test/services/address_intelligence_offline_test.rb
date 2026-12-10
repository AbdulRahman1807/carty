# frozen_string_literal: true

require "test_helper"

# What a store with no address provider configured runs: the offline MockProvider and the
# AddressValidator rules it applies, plus the AddressIntelligence fallbacks around any provider.
class AddressIntelligenceOfflineTest < ActiveSupport::TestCase
  setup do
    @mock = AddressIntelligence::MockProvider.new
    @saved_geocoding = ENV["ENABLE_SIMULATED_GEOCODING"]
    ENV.delete("ENABLE_SIMULATED_GEOCODING")
  end

  teardown do
    @saved_geocoding ? ENV["ENABLE_SIMULATED_GEOCODING"] = @saved_geocoding : ENV.delete("ENABLE_SIMULATED_GEOCODING")
  end

  def address(overrides = {})
    { "full_name" => "Asha Rao", "address" => "12 MG Road", "city" => "Bengaluru", "state" => "Karnataka",
      "postal_code" => "560001", "country" => "IN", "phone_number" => "9876543210", }.merge(overrides)
  end

  def errors_for(overrides)
    AddressValidator.validate(address(overrides)).errors
  end

  # --- AddressValidator ------------------------------------------------------------------------

  test "a complete Indian address is valid" do
    result = AddressValidator.validate(address)

    assert result.valid?
    assert_empty result.errors
  end

  test "each required field is checked for presence and length" do
    {
      { "full_name" => "" } => "Full name can't be blank",
      { "full_name" => "A" } => "Full name must be at least 2 characters",
      { "full_name" => "A" * 101 } => "Full name must not exceed 100 characters",
      { "address" => "" } => "Street address can't be blank",
      { "address" => "12" } => "Street address must be at least 3 characters",
      { "address" => "A" * 256 } => "Street address must not exceed 255 characters",
      { "city" => "" } => "City can't be blank",
      { "city" => "B" } => "City must be at least 2 characters",
      { "city" => "B" * 101 } => "City must not exceed 100 characters",
      { "state" => "" } => "State / Union Territory can't be blank",
      { "state" => "K" } => "State / Union Territory is too short",
      { "postal_code" => "" } => "PIN Code can't be blank",
      { "phone_number" => "" } => "Phone number can't be blank",
      { "email" => "not-an-email" } => "Email address is invalid",
    }.each do |change, error|
      assert_equal [error], errors_for(change), "for #{change.inspect}"
    end
  end

  test "a street given as address_line_1 and a PIN given as zip_code are accepted" do
    data = address.except("address", "postal_code").merge("address_line_1" => "12 MG Road", "zip_code" => "560001")

    assert AddressValidator.validate(data).valid?
  end

  test "an Indian PIN is six digits not starting with zero" do
    %w[012345 56001 5600011 560-001].each do |pin|
      assert_equal ["Invalid 6-digit postal code format. PIN code must be a valid 6-digit Indian postal code"], errors_for("postal_code" => pin), pin
    end
  end

  test "an Indian mobile number is ten digits starting 6 to 9, with or without +91" do
    ["+91 98765 43210", "98765-43210"].each { |phone| assert_empty errors_for("phone_number" => phone), phone }
    ["5876543210", "987654321", "+1 98765 43210"].each do |phone|
      assert_equal ["Phone number must be a valid 10-digit Indian mobile number"], errors_for("phone_number" => phone), phone
    end
  end

  test "other countries use their own postal format and an international phone number" do
    us = address("country" => "us", "state" => "CA", "postal_code" => "94105-1234", "phone_number" => "+1 415 555 0100")
    assert AddressValidator.validate(us).valid?

    assert_equal ["Invalid ZIP Code format for United States"], errors_for("country" => "US", "state" => "CA", "postal_code" => "9410", "phone_number" => "+14155550100")
    assert_equal ["Phone number must be a valid international phone number with country dialing code"],
                 errors_for("country" => "US", "state" => "CA", "postal_code" => "94105", "phone_number" => "0123")
  end

  test "a country with no state requirement and no postal code needed accepts both blank" do
    assert AddressValidator.validate(address("country" => "ZZ", "state" => "", "postal_code" => "", "phone_number" => "+44 20 7946 0958")).valid?
  end

  test "the address may come as JSON text or parameters; anything else is treated as empty" do
    assert AddressValidator.validate(address.to_json).valid?
    assert AddressValidator.validate(ActionController::Parameters.new(address)).valid?

    empty_errors = AddressValidator.validate(nil).errors
    assert_includes empty_errors, "Full name can't be blank"
    assert_equal empty_errors, AddressValidator.validate("{not json").errors
    assert_equal empty_errors, AddressValidator.validate("[1, 2]").errors
    assert_equal empty_errors, AddressValidator.validate(42).errors
  end

  # --- MockProvider ----------------------------------------------------------------------------

  test "the offline check only says the address passes the rules, never that it is confirmed" do
    result = @mock.validate_and_standardize(address)

    assert_equal [true, :heuristic_checked], [result.valid?, result.verdict]
    assert_not result.confirmed?
    assert result.able_to_verify?
    assert_not result.has_corrections?
    assert_equal({ heuristic_landmark_detected: false, offline_mock: true, geocoded: false, verified_coordinates: false }, result.metadata)
  end

  test "the offline check tidies the city, names the state from its code, and pulls a landmark out of the street" do
    result = @mock.validate_and_standardize(address("address" => "4th Cross, opposite Forum Mall, Koramangala", "city" => "new  delhi", "state" => "dl"))

    assert_equal({ "address_line_1" => "4th Cross, opposite Forum Mall, Koramangala", "landmark" => "opposite Forum Mall", "city" => "New Delhi",
                   "state" => "Delhi", "postal_code" => "560001", "country" => "IN", },
                 result.standardized_address)
    assert_equal %i[city landmark state], result.differences.keys.sort
    assert result.has_corrections?
    assert result.metadata[:heuristic_landmark_detected]
  end

  test "a landmark the customer typed is kept and not looked for in the street" do
    result = @mock.validate_and_standardize(address("address" => "12 MG Road, near Metro", "landmark" => "Big Temple"))

    assert_equal "Big Temple", result.standardized_address["landmark"]
    assert_not result.differences.key?(:landmark)
  end

  test "an address that fails the rules is unconfirmed, with the reasons" do
    result = @mock.validate_and_standardize(address("phone_number" => "123"))

    assert_equal [false, :unconfirmed], [result.valid?, result.verdict]
    assert_equal ["Phone number must be a valid 10-digit Indian mobile number"], result.messages
  end

  test "a PIN typed with a space is refused, though the tidied address would drop the space" do
    result = @mock.validate_and_standardize(address("postal_code" => "560 001"))

    assert_equal :unconfirmed, result.verdict
    assert_equal "560001", result.standardized_address["postal_code"]
  end

  test "offline coordinates are off unless simulated geocoding is switched on, and then only rough ones for known Indian PINs" do
    assert_nil @mock.geocode(address)

    ENV["ENABLE_SIMULATED_GEOCODING"] = "true"
    geo = @mock.geocode(address)
    assert_equal [12.9716, 77.5946, false, true], geo.values_at(:latitude, :longitude, :verified, :simulated)
    assert_nil @mock.geocode(address("postal_code" => "999999"))
    assert_nil @mock.geocode(address("country" => "US", "postal_code" => "94105"))
    assert_nil @mock.geocode(address("postal_code" => ""))

    result = @mock.validate_and_standardize(address)
    assert result.metadata[:geocoded]
    assert_not result.verified_geocoded?
  end

  test "offline suggestions match a place, city or PIN, at most five" do
    assert_equal ["Gachibowli"], @mock.autocomplete(" GACHI ").pluck(:main_text)
    assert_equal ["Hauz Khas"], @mock.autocomplete("110016").pluck(:main_text)
    assert_equal 5, @mock.autocomplete("bengaluru").size
    assert_equal({ place_id: "mock_400076_powai", description: "Powai, Mumbai, Maharashtra, India", main_text: "Powai",
                   secondary_text: "Mumbai, Maharashtra, India", postal_code: "400076", provider: "MockProvider", },
                 @mock.autocomplete("powai").sole)
    assert_empty @mock.autocomplete("p")
    assert_empty @mock.autocomplete(nil)
  end

  # --- AddressIntelligence ---------------------------------------------------------------------

  def failing_provider
    provider = Object.new
    %i[validate_and_standardize geocode].each { |m| provider.define_singleton_method(m) { |*| raise "provider down" } }
    provider.define_singleton_method(:autocomplete) { |*, **| raise "provider down" }
    provider
  end

  test "when the provider raises, checks and suggestions come from the offline provider and geocoding gives nothing" do
    AddressIntelligence.stub(:provider, failing_provider) do
      assert_equal "MockProvider", AddressIntelligence.validate_and_standardize(address).provider
      assert_equal ["Powai"], AddressIntelligence.autocomplete("powai").pluck(:main_text)
      assert_nil AddressIntelligence.geocode(address)
    end
  end

  test "the provider can be chosen per store, ahead of the environment" do
    store = organizations(:default)
    store.business_settings = store.business_settings.to_h.merge("address_intelligence_provider" => "osm")
    AddressIntelligence.reset_providers!

    assert_instance_of AddressIntelligence::NominatimProvider, AddressIntelligence.provider(store)
  ensure
    AddressIntelligence.reset_providers!
  end

  test "provider info says when a provider is chosen but not set up" do
    original = ENV["ADDRESS_INTELLIGENCE_PROVIDER"]
    saved_keys = ENV.to_h.slice("GOOGLE_MAPS_API_KEY", "GOOGLE_ADDRESS_VALIDATION_API_KEY")
    saved_keys.each_key { |k| ENV.delete(k) }
    AddressIntelligence.reset_providers!

    ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = "google"
    assert_equal({ provider: "GoogleAddressValidationProvider", configured: false, fallback_active: true }, AddressIntelligence.provider_info)

    ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = "mock"
    assert_equal({ provider: "MockProvider", configured: true, fallback_active: false }, AddressIntelligence.provider_info)
  ensure
    original ? ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = original : ENV.delete("ADDRESS_INTELLIGENCE_PROVIDER")
    saved_keys&.each { |k, v| ENV[k] = v }
    AddressIntelligence.reset_providers!
  end

  test "a provider that implements nothing says so" do
    provider = AddressIntelligence::Provider.new

    assert_equal "Provider", provider.name
    assert provider.configured?
    assert_raises(NotImplementedError) { provider.validate_and_standardize({}) }
    assert_raises(NotImplementedError) { provider.autocomplete("x") }
    assert_raises(NotImplementedError) { provider.geocode({}) }
  end

  test "a result serialises every field" do
    result = AddressIntelligence::Result.new(verdict: "confirmed", geocode: { verified: true }, messages: "one")

    assert result.confirmed?
    assert result.verified_geocoded?
    assert_equal ["one"], result.messages
    assert_equal "confirmed", result.as_json["verdict"]
    assert_equal %w[differences geocode messages metadata original_address provider standardized_address valid verdict], result.as_json.keys.sort
  end
end
