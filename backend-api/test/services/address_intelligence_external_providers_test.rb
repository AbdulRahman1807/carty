# frozen_string_literal: true

require "test_helper"

# The Google and OpenStreetMap (Nominatim) adapters, with Net::HTTP replaced by a fake. The rule
# both follow: when the service can't answer, the result is :unable_to_verify (never "valid"),
# and autocomplete falls back to the offline list.
class AddressIntelligenceExternalProvidersTest < ActiveSupport::TestCase
  # Stands in for a Net::HTTP connection: records how it was set up and what was asked, and
  # answers with `response` (or raises it, if it is an exception).
  class FakeHttp
    attr_accessor :use_ssl, :open_timeout, :read_timeout
    attr_reader :host, :port, :requests

    def initialize(response)
      @response = response
      @requests = []
    end

    def open(host, port)
      @host = host
      @port = port
      self
    end

    def request(req)
      @requests << req
      answer
    end

    def get(path)
      @requests << path
      answer
    end

    private

    def answer
      raise @response if @response.is_a?(Exception)

      @response
    end
  end

  setup do
    @saved_env = ENV.to_h.slice("GOOGLE_MAPS_API_KEY", "GOOGLE_ADDRESS_VALIDATION_API_KEY", "NOMINATIM_BASE_URL")
    ENV.delete("GOOGLE_MAPS_API_KEY")
    ENV.delete("GOOGLE_ADDRESS_VALIDATION_API_KEY")
    ENV.delete("NOMINATIM_BASE_URL")
    @google = AddressIntelligence::GoogleAddressValidationProvider.new
    @nominatim = AddressIntelligence::NominatimProvider.new
  end

  teardown do
    %w[GOOGLE_MAPS_API_KEY GOOGLE_ADDRESS_VALIDATION_API_KEY NOMINATIM_BASE_URL].each { |k| ENV.delete(k) }
    @saved_env.each { |k, v| ENV[k] = v }
  end

  def http_response(klass, code, body)
    response = klass.new("1.1", code, "")
    response.define_singleton_method(:body) { body }
    response
  end

  def ok(body) = http_response(Net::HTTPOK, "200", body.is_a?(String) ? body : body.to_json)

  def with_http(response)
    fake = FakeHttp.new(response)
    Net::HTTP.stub(:new, ->(host, port, *) { fake.open(host, port) }) { yield fake }
  end

  def address(overrides = {})
    { "address" => "12 MG Road", "address_line_2" => "Flat 4", "landmark" => "City Mall", "city" => "Bengaluru",
      "state" => "Karnataka", "postal_code" => "560001", "country" => "in", }.merge(overrides)
  end

  def assert_unable_to_verify(result, message)
    assert_equal :unable_to_verify, result.verdict
    assert_nil result.valid
    assert_not result.able_to_verify?
    assert_nil result.geocode
    assert_includes result.messages.join, message
    assert result.metadata[:external_provider_error]
  end

  # --- Google -----------------------------------------------------------------------------------

  def google_reply(granularity: "PREMISE", complete: true, postal: {}, location: { "latitude" => 12.97, "longitude" => 77.59 })
    postal_address = { "addressLines" => ["12, Mahatma Gandhi Rd"], "locality" => "Bengaluru", "administrativeArea" => "KA",
                       "postalCode" => "560001", "regionCode" => "IN", }.merge(postal)
    verdict = { "validationGranularity" => granularity, "addressComplete" => complete, "hasUnconfirmedComponents" => !complete }
    { "result" => { "verdict" => verdict, "geocode" => { "location" => location }, "address" => { "postalAddress" => postal_address } } }
  end

  test "Google without an API key says it can't verify, without making a request" do
    with_http(RuntimeError.new("must not be called")) do |http|
      result = @google.validate_and_standardize(address)

      assert_not @google.configured?
      assert_unable_to_verify(result, "API key is not configured")
      assert_equal address, result.standardized_address
      assert_empty http.requests
    end
  end

  test "Google is sent the address lines, a landmark as 'Near ...', and the key, with short timeouts" do
    ENV["GOOGLE_ADDRESS_VALIDATION_API_KEY"] = "test-google-key"

    with_http(ok(google_reply)) do |http|
      @google.validate_and_standardize(address)

      request = http.requests.sole
      assert_equal ["addressvalidation.googleapis.com", true, 2, 3], [http.host, http.use_ssl, http.open_timeout, http.read_timeout]
      assert_includes request.path, "key=test-google-key"
      body = JSON.parse(request.body)
      assert_equal ["12 MG Road", "Flat 4", "Near City Mall"], body.dig("address", "addressLines")
      assert_equal ["IN", "Bengaluru", "Karnataka", "560001"], body["address"].values_at("regionCode", "locality", "administrativeArea", "postalCode")
      assert_equal false, body["enableUspsCass"]
    end
  end

  test "Google checks US addresses against USPS" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"

    with_http(ok(google_reply)) do |http|
      @google.validate_and_standardize(address("country" => "US"))

      assert_equal true, JSON.parse(http.requests.sole.body)["enableUspsCass"]
    end
  end

  test "a complete address Google places at the building is confirmed, with Google's spelling and the customer's landmark" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"

    result = with_http(ok(google_reply)) { @google.validate_and_standardize(address) }

    assert_equal [true, :confirmed], [result.valid?, result.verdict]
    assert result.confirmed?
    assert_equal({ "address_line_1" => "12, Mahatma Gandhi Rd", "address_line_2" => "Flat 4", "landmark" => "City Mall", "city" => "Bengaluru",
                   "state" => "KA", "postal_code" => "560001", "country" => "IN", },
                 result.standardized_address)
    assert_equal({ latitude: 12.97, longitude: 77.59, accuracy: "PREMISE" }, result.geocode)
    assert_equal({ google_granularity: "PREMISE", has_unconfirmed_components: false }, result.metadata)
  end

  test "a complete address Google places only at the street is plausible; an incomplete one is unconfirmed and invalid" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"

    plausible = with_http(ok(google_reply(granularity: "ROUTE"))) { @google.validate_and_standardize(address) }
    assert_equal [true, :plausible], [plausible.valid?, plausible.verdict]

    incomplete = with_http(ok(google_reply(complete: false, location: {}))) { @google.validate_and_standardize(address) }
    assert_equal [false, :unconfirmed], [incomplete.valid?, incomplete.verdict]
    assert_nil incomplete.geocode
    assert incomplete.metadata[:has_unconfirmed_components]
  end

  test "fields Google leaves out keep what the customer typed" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"
    reply = { "result" => { "verdict" => { "addressComplete" => true } } }

    result = with_http(ok(reply)) { @google.validate_and_standardize(address) }

    assert_equal ["12 MG Road", "Bengaluru", "Karnataka", "560001", "IN"],
                 result.standardized_address.values_at("address_line_1", "city", "state", "postal_code", "country")
  end

  test "an error status, an exception or a body that isn't JSON from Google means unable to verify" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"

    failed = with_http(http_response(Net::HTTPForbidden, "403", "{}")) { @google.validate_and_standardize(address) }
    assert_unable_to_verify(failed, "returned HTTP 403")

    timed_out = with_http(Net::OpenTimeout.new("execution expired")) { @google.validate_and_standardize(address) }
    assert_unable_to_verify(timed_out, "External verification unavailable: execution expired")

    garbled = with_http(ok("<html>")) { @google.validate_and_standardize(address) }
    assert_unable_to_verify(garbled, "External verification unavailable")
  end

  test "Google geocoding is the location from validation" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"

    assert_equal 12.97, with_http(ok(google_reply)) { @google.geocode(address) }[:latitude]
  end

  test "Google autocomplete returns up to five places, sending the country and session token" do
    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"
    predictions = (1..6).map do |i|
      { "place_id" => "p#{i}", "description" => "Place #{i}, Bengaluru", "structured_formatting" => { "main_text" => "Place #{i}", "secondary_text" => "Bengaluru" } }
    end
    predictions[1] = { "place_id" => "p2", "description" => "Bare place" }

    with_http(ok("predictions" => predictions)) do |http|
      suggestions = @google.autocomplete("place", country_code: "IN", session_token: "tok-1")

      assert_equal %w[p1 p2 p3 p4 p5], suggestions.pluck(:place_id)
      assert_equal({ place_id: "p1", description: "Place 1, Bengaluru", main_text: "Place 1", secondary_text: "Bengaluru",
                     provider: "GoogleAddressValidationProvider", }, suggestions.first)
      assert_equal ["Bare place", ""], suggestions.second.values_at(:main_text, :secondary_text)
      query = Rack::Utils.parse_query(URI(http.requests.sole).query)
      assert_equal ["place", "country:in", "geocode", "tok-1"], query.values_at("input", "components", "types", "sessiontoken")
    end
  end

  test "Google autocomplete uses the offline list when unconfigured, refused or failing" do
    with_http(RuntimeError.new("must not be called")) do
      assert_equal ["Powai"], @google.autocomplete("powai").pluck(:main_text)
    end

    ENV["GOOGLE_MAPS_API_KEY"] = "test-google-key"
    with_http(http_response(Net::HTTPTooManyRequests, "429", "{}")) do
      assert_equal ["MockProvider"], @google.autocomplete("powai").pluck(:provider)
    end
    with_http(Errno::ECONNRESET.new) do
      assert_equal ["MockProvider"], @google.autocomplete("powai").pluck(:provider)
    end
  end

  # --- Nominatim --------------------------------------------------------------------------------

  def osm_place(address_details = { "town" => "Whitefield", "state" => "Karnataka", "postcode" => "560066" })
    { "lat" => "12.9698", "lon" => "77.7500", "type" => "house", "osm_id" => 42, "display_name" => "12, Main Rd, Whitefield, Karnataka",
      "address" => address_details, }
  end

  test "an address OpenStreetMap finds is confirmed, with its place and coordinates; the customer's lines and landmark are kept" do
    with_http(ok([osm_place])) do |http|
      result = @nominatim.validate_and_standardize(address)

      assert_equal [true, :confirmed], [result.valid?, result.verdict]
      assert_equal({ "address_line_1" => "12 MG Road", "address_line_2" => "Flat 4", "landmark" => "City Mall", "city" => "Whitefield",
                     "state" => "Karnataka", "postal_code" => "560066", "country" => "IN", },
                   result.standardized_address)
      assert_equal({ latitude: 12.9698, longitude: 77.75, accuracy: "house" }, result.geocode)
      assert_equal({ osm_id: 42, display_name: "12, Main Rd, Whitefield, Karnataka" }, result.metadata)

      request = http.requests.sole
      assert_equal ["nominatim.openstreetmap.org", true], [http.host, http.use_ssl]
      assert_equal "Carty-Ecommerce-AddressValidator/1.0", request["User-Agent"]
      query = Rack::Utils.parse_query(URI(request.path).query)
      assert_equal ["12 MG Road, Bengaluru, Karnataka, 560001, in", "in", "1"], query.values_at("q", "countrycodes", "limit")
    end
  end

  test "OpenStreetMap's city, else town, else village, else what the customer typed" do
    {
      { "city" => "Bengaluru", "town" => "Whitefield", "village" => "Hoodi" } => "Bengaluru",
      { "town" => "Whitefield", "village" => "Hoodi" } => "Whitefield",
      { "village" => "Hosakote" } => "Hosakote",
      {} => "Bengaluru",
    }.each do |details, city|
      result = with_http(ok([osm_place(details)])) { @nominatim.validate_and_standardize(address) }

      assert_equal city, result.standardized_address["city"]
    end
  end

  test "a self-hosted Nominatim over plain HTTP is used without TLS" do
    ENV["NOMINATIM_BASE_URL"] = "http://nominatim.internal:8080"

    with_http(ok([osm_place])) do |http|
      @nominatim.validate_and_standardize(address)

      assert_equal ["nominatim.internal", 8080, false], [http.host, http.port, http.use_ssl]
    end
  end

  test "no match, an error status or an exception from OpenStreetMap means unable to verify" do
    assert_unable_to_verify(with_http(ok([])) { @nominatim.validate_and_standardize(address) }, "No matching address found")
    assert_unable_to_verify(with_http(http_response(Net::HTTPServiceUnavailable, "503", "")) { @nominatim.validate_and_standardize(address) },
                            "Nominatim returned HTTP 503")
    assert_unable_to_verify(with_http(SocketError.new("getaddrinfo failed")) { @nominatim.validate_and_standardize(address) },
                            "Nominatim service error: getaddrinfo failed")
  end

  test "OpenStreetMap geocoding is the location from validation" do
    assert_equal 77.75, with_http(ok([osm_place])) { @nominatim.geocode(address) }[:longitude]
    assert_nil with_http(ok([])) { @nominatim.geocode(address) }
  end

  test "OpenStreetMap autocomplete splits each place into its first part and the rest" do
    with_http(ok([osm_place])) do |http|
      suggestions = @nominatim.autocomplete("whitefield", country_code: "IN")

      assert_equal [{ place_id: "osm_42", description: "12, Main Rd, Whitefield, Karnataka", main_text: "12",
                      secondary_text: "Main Rd, Whitefield, Karnataka", provider: "NominatimProvider", }],
                   suggestions
      assert_equal %w[in 5], Rack::Utils.parse_query(URI(http.requests.sole.path).query).values_at("countrycodes", "limit")
    end
  end

  test "OpenStreetMap autocomplete uses the offline list when refused or failing" do
    with_http(http_response(Net::HTTPTooManyRequests, "429", "")) do
      assert_equal ["MockProvider"], @nominatim.autocomplete("powai").pluck(:provider)
    end
    with_http(Net::ReadTimeout.new) do
      assert_equal ["Powai"], @nominatim.autocomplete("powai").pluck(:main_text)
    end
  end
end
