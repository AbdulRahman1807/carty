# frozen_string_literal: true

require "test_helper"

# The address form's lookups: countries, a country's states, popular cities, address
# suggestions, the address check, and the PIN lookups and delivery estimate. All are open to
# guests (checkout without an account). The PIN data itself is tested in PinStateLookupTest.
# The provider defaults to the offline mock.
class Api::V1::AddressMetadataControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_provider = ENV["ADDRESS_INTELLIGENCE_PROVIDER"]
    ENV.delete("ADDRESS_INTELLIGENCE_PROVIDER")
    AddressIntelligence.reset_providers!
  end

  teardown do
    @original_provider ? ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = @original_provider : ENV.delete("ADDRESS_INTELLIGENCE_PROVIDER")
    AddressIntelligence.reset_providers!
  end

  def data
    response.parsed_body["data"]
  end

  def failing_provider
    provider = Object.new
    provider.define_singleton_method(:validate_and_standardize) { |*| raise "provider down" }
    provider.define_singleton_method(:autocomplete) { |*, **| raise "provider down" }
    provider
  end

  # --- countries -----------------------------------------------------------------------------

  test "the country list puts India first, says where the store delivers, and leaves out each country's states" do
    get "/api/v1/address_metadata"

    assert_response :success
    assert_equal "IN", data.first["code"]
    by_code = data.index_by { |c| c["code"] }
    assert_equal [true, "PIN Code", "+91"], by_code["IN"].values_at("delivery_supported", "postal_label", "phone_code")
    assert_equal false, by_code["US"]["delivery_supported"]
    assert_not by_code["IN"].key?("subdivisions")
  end

  test "a store that ships abroad lists those countries as delivered to" do
    store = organizations(:default)
    store.update!(business_settings: store.business_settings.to_h.merge("supported_shipping_countries" => %w[in us]))

    get "/api/v1/address_metadata"

    by_code = data.index_by { |c| c["code"] }
    assert_equal [true, true, false], by_code.values_at("IN", "US", "GB").pluck("delivery_supported")
  end

  test "one country comes with its states, whatever the case of the code" do
    get "/api/v1/address_metadata/%20in%20"

    assert_response :success
    assert_equal ["IN", "India", true], data.values_at("code", "name", "subdivision_required")
    assert_includes data["subdivisions"], { "code" => "KA", "name" => "Karnataka" }
  end

  test "a country not in the data gets a lenient default with no states" do
    get "/api/v1/address_metadata/ZZ"

    assert_response :success
    assert_equal ["ZZ", false, false, []], data.values_at("code", "postal_required", "delivery_supported", "subdivisions")
  end

  # --- cities --------------------------------------------------------------------------------

  test "popular cities for an Indian state, matching the state name in any case" do
    get "/api/v1/address_metadata/cities", params: { country: "in", state: " karnataka " }

    assert_response :success
    assert_equal "Bengaluru", data.first
    assert_includes data, "Mysuru"
  end

  test "an Indian state not in the list has no city suggestions" do
    get "/api/v1/address_metadata/cities", params: { country: "IN", state: "Atlantis" }

    assert_equal [], data
  end

  test "other countries get their major cities, whatever the state, and unknown ones get none" do
    get "/api/v1/address_metadata/cities", params: { country: "us", state: "anything" }
    assert_includes data, "New York"

    get "/api/v1/address_metadata/cities", params: { country: "JP" }
    assert_includes data, "Tokyo"

    get "/api/v1/address_metadata/cities", params: { country: "BR" }
    assert_equal [], data
  end

  # --- autocomplete ------------------------------------------------------------------------------

  test "address suggestions come from the offline list by default, by place name or PIN" do
    get "/api/v1/address_metadata/autocomplete", params: { q: "kora" }

    assert_response :success
    assert_equal([["Koramangala", "560034", "MockProvider"]], data.map { |s| s.values_at("main_text", "postal_code", "provider") })

    get "/api/v1/address_metadata/autocomplete", params: { query: "400069" }
    assert_equal ["Andheri East"], data.pluck("main_text")
  end

  test "a query shorter than two characters gets no suggestions" do
    get "/api/v1/address_metadata/autocomplete", params: { q: "k" }

    assert_response :success
    assert_equal [], data
  end

  test "suggestions still come, from the offline list, when the configured provider fails" do
    AddressIntelligence.stub(:provider, failing_provider) do
      get "/api/v1/address_metadata/autocomplete", params: { q: "Powai", country: "IN" }
    end

    assert_response :success
    assert_equal ["Powai"], data.pluck("main_text")
  end

  # --- validate ------------------------------------------------------------------------------

  def valid_address(overrides = {})
    {
      full_name: "Asha Rao", address: "12 MG Road, near City Mall", city: "bengaluru south",
      state: "ka", postal_code: "560001", country: "IN", phone_number: "+91 98765 43210",
    }.merge(overrides)
  end

  test "a valid address is checked offline: tidied up and marked as not confirmed by any postal database" do
    post "/api/v1/address_metadata/validate", params: { address: valid_address }, as: :json

    assert_response :success
    assert_equal [true, "heuristic_checked", "MockProvider"], data.values_at("valid", "verdict", "provider")
    assert_equal({ "address_line_1" => "12 MG Road, near City Mall", "landmark" => "near City Mall", "city" => "Bengaluru South",
                   "state" => "Karnataka", "postal_code" => "560001", "country" => "IN", },
                 data["standardized_address"])
    assert_equal %w[city landmark state], data["differences"].keys.sort
    assert_nil data["geocode"]
    assert_equal false, data.dig("metadata", "verified_coordinates")
    assert_equal [], data["messages"]
  end

  test "the address can also be sent as top-level fields" do
    post "/api/v1/address_metadata/validate", params: valid_address, as: :json

    assert_response :success
    assert_equal [true, "Karnataka"], [data["valid"], data.dig("standardized_address", "state")]
  end

  test "an invalid address is reported as unconfirmed with the reasons" do
    post "/api/v1/address_metadata/validate", params: { address: valid_address(postal_code: "12345", phone_number: "12345") }, as: :json

    assert_response :success
    assert_equal [false, "unconfirmed"], data.values_at("valid", "verdict")
    assert_includes data["messages"], "Phone number must be a valid 10-digit Indian mobile number"
    assert(data["messages"].any? { |m| m.start_with?("Invalid 6-digit postal code") })
  end

  test "when the configured provider fails the check falls back to the offline one and never claims confirmation" do
    AddressIntelligence.stub(:provider, failing_provider) do
      post "/api/v1/address_metadata/validate", params: { address: valid_address }, as: :json
    end

    assert_response :success
    assert_equal ["heuristic_checked", "MockProvider"], data.values_at("verdict", "provider")
  end

  # --- PIN lookups and delivery estimate -------------------------------------------------------

  test "the PIN check says whether the chosen state is one India Post lists for the PIN" do
    get "/api/v1/address_metadata/pin_check", params: { pin: "641023", state: "Karnataka" }
    assert_response :success
    assert_equal ["mismatch", "Karnataka", ["Tamil Nadu"]], data.values_at("status", "selected_state", "expected_states")

    get "/api/v1/address_metadata/pin_check", params: { pin: "641023", state: "Tamil Nadu" }
    assert_equal "match", data["status"]

    get "/api/v1/address_metadata/pin_check", params: { pin: "641023", state: "Karnataka", country: "US" }
    assert_equal "unknown", data["status"], "only Indian PINs are checked"
  end

  test "the PIN lookup fills in the state, and leaves it empty for a PIN it doesn't know" do
    get "/api/v1/address_metadata/pin_lookup", params: { pin: "641023" }
    assert_response :success
    assert_equal "Tamil Nadu", data["state"]

    get "/api/v1/address_metadata/pin_lookup", params: { pin: "999999" }
    assert_response :success
    assert_nil data["state"]
  end

  test "the delivery estimate for a PIN, typed with or without a space" do
    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "641 023" }

    assert_response :success
    assert_equal ["641023", true, "Tamil Nadu"], data.values_at("pin", "serviceable", "state")
    assert data["delivery_label"].present?
  end

  test "a PIN the store doesn't deliver to is reported as not serviceable" do
    organizations(:default).update!(business_settings: organizations(:default).business_settings.to_h.merge("unserviceable_pincodes" => ["641023"]))

    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "641023" }
    assert_response :success
    assert_equal [false, nil], data.values_at("serviceable", "delivery_days")
    assert_match(/don't deliver/, data["message"])

    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "999999" }
    assert_equal false, data["serviceable"]
  end
end
