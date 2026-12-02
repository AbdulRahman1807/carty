require "test_helper"

# Advisory PIN-to-state check. It must never be stricter than the data supports: anything it
# can't vouch for is "unknown", and a PIN listed under several states matches any of them.
class PinStateLookupTest < ActiveSupport::TestCase
  HEADER = "Circle Name,Region Name,Division Name,Office Name,Pincode,OfficeType,Delivery,District,StateName\n".freeze

  def build(rows)
    PinStateLookup.build_from_csv(StringIO.new(HEADER + rows.join("\n") + "\n"))
  end

  test "committed data: match, mismatch and the customer's selection is reported as given" do
    assert_equal "match", PinStateLookup.check(pin: "641023", state: "Tamil Nadu").status
    assert_equal "match", PinStateLookup.check(pin: "560001", state: "KA").status, "state codes are accepted"

    r = PinStateLookup.check(pin: "641023", state: "Karnataka")
    assert r.mismatch?
    assert_equal "Karnataka", r.selected_state
    assert_equal ["Tamil Nadu"], r.expected_states
  end

  test "committed data: PINs listed under several states match any of them" do
    assert_equal "match", PinStateLookup.check(pin: "503145", state: "Telangana").status
    assert_equal "match", PinStateLookup.check(pin: "503145", state: "Andhra Pradesh").status
  end

  test "committed data: Puducherry enclaves and Ladakh are mapped to their GST states" do
    assert_equal "match", PinStateLookup.check(pin: "533464", state: "Puducherry").status, "Yanam"
    assert_equal "match", PinStateLookup.check(pin: "673310", state: "Puducherry").status, "Mahe"
    assert_equal "match", PinStateLookup.check(pin: "194101", state: "Ladakh").status, "Leh"
  end

  test "anything it can't vouch for is unknown, never a mismatch" do
    assert_equal "unknown", PinStateLookup.check(pin: "999999", state: "Delhi").status, "PIN not in the directory"
    assert_equal "unknown", PinStateLookup.check(pin: "110001", state: "Narnia").status, "unrecognised state"
    assert_equal "unknown", PinStateLookup.check(pin: "11000", state: "Delhi").status, "malformed PIN"
    assert_equal "unknown", PinStateLookup.check(pin: "110001", state: "", country: "IN").status
    assert_equal "unknown", PinStateLookup.check(pin: "110001", state: "Delhi", country: "US").status
  end

  test "builder fixes directory spellings, merged UTs, Ladakh and Puducherry enclaves" do
    built = build([
      "A,B,C,Port Blair HO,744101,HO,Delivery,SOUTH ANDAMAN,Andaman and Nico.In.",
      "A,B,C,Raipur HO,492001,HO,Delivery,RAIPUR,Chattisgarh",
      "A,B,C,Silvassa SO,396230,SO,Delivery,DADRA & NAGAR HAVELI,Dadra and Nagar Hav.",
      "A,B,C,Daman SO,396210,SO,Delivery,DAMAN,Daman and Diu",
      "A,B,C,Leh HO,194101,HO,Delivery,Leh,Jammu and Kashmir",
      "A,B,C,Yanam SO,533464,SO,Delivery,YANAM,Andhra Pradesh",
      "A,B,C,Shillong HO,793001,HO,Delivery,EAST KHASI HILLS,Megalaya",
      "A,B,C,Pondicherry HO,605001,HO,Delivery,PONDICHERRY,Pondicherry",
    ])
    states = built["states"]
    assert_equal [744101], states["Andaman and Nicobar Islands"]
    assert_equal [492001], states["Chhattisgarh"]
    assert_equal [396210, 396230], states["Dadra and Nagar Haveli and Daman and Diu"]
    assert_equal [194101], states["Ladakh"]
    assert_nil states["Jammu and Kashmir"], "Leh is Ladakh, not J&K"
    assert_equal [533464], states["Andhra Pradesh"]
    assert_equal [533464, 605001], states["Puducherry"]
    assert_equal [793001], states["Meghalaya"]
    assert_equal 8, built["_metadata"]["post_office_rows"]
    assert_equal 1, built["_metadata"]["multi_state_pins"]
  end

  def state_and_city(pin)
    place = PinStateLookup.place_for(pin: pin)
    [place.state, place.city]
  end

  test "committed data: a PIN fills in its state and city when India Post is unambiguous" do
    assert_equal ["Karnataka", "Bengaluru"], state_and_city("560001")
    assert_equal ["Tamil Nadu", "Coimbatore"], state_and_city(" 641 023 ")
    assert_equal ["Ladakh", "Leh"], state_and_city("194101")
  end

  test "committed data: Mumbai's and Delhi's districts fill in as the city people write" do
    assert_equal "Mumbai", PinStateLookup.place_for(pin: "400050").city, "Mumbai Subueban, misspelt upstream"
    assert_equal "Mumbai", PinStateLookup.place_for(pin: "400001").city
    assert_equal "Delhi", PinStateLookup.place_for(pin: "110017").city, "South Delhi district"
  end

  test "committed data: a PIN under several states fills in neither, and an unknown PIN nothing" do
    place = PinStateLookup.place_for(pin: "503145")
    assert_equal ["found", nil, nil], [place.status, place.state, place.city]
    assert_equal ["Andhra Pradesh", "Telangana"], place.states.sort

    assert_equal "unknown", PinStateLookup.place_for(pin: "999999").status
    assert_equal "unknown", PinStateLookup.place_for(pin: "56000").status
    assert_equal "unknown", PinStateLookup.place_for(pin: "560001", country: "US").status
  end

  test "builder records each PIN's districts, named as people write them" do
    built = build([
      "A,B,C,Bangalore GPO,560001,HO,Delivery,BENGALURU,Karnataka",
      "A,B,C,Hosur SO,635109,SO,Delivery,KRISHNAGIRI,Tamil Nadu",
      "A,B,C,Border SO,635109,SO,Delivery,DHARMAPURI,Tamil Nadu",
      "A,B,C,Basirhat SO,743411,SO,Delivery,NORTH 24  PARGANAS,West Bengal",
    ])
    assert_equal({ "Bengaluru" => [560001] }, built["districts"]["Karnataka"])
    assert_equal({ "Dharmapuri" => [635109], "Krishnagiri" => [635109] }, built["districts"]["Tamil Nadu"])
    assert_equal({ "North 24 Parganas" => [743411] }, built["districts"]["West Bengal"])
  end

  test "builder tolerates invalid bytes in office names" do
    csv = HEADER.b + "A,B,C,Bad \xFF Name SO,560001,SO,Delivery,BANGALORE,Karnataka\n".b
    assert_equal [560001], PinStateLookup.build_from_csv(StringIO.new(csv))["states"]["Karnataka"]
  end

  test "builder fails loudly on a state it can't map" do
    error = assert_raises(ArgumentError) { build(["A,B,C,X SO,560001,SO,Delivery,X,Atlantis"]) }
    assert_match "Atlantis", error.message
  end

  test "builder rejects a file with no PIN rows" do
    assert_raises(ArgumentError) { build(["not,a,pincode,file"]) }
  end
end

class PinCheckEndpointTest < ActionDispatch::IntegrationTest
  test "reports a mismatch without requiring sign-in" do
    get "/api/v1/address_metadata/pin_check", params: { country: "IN", pin: "641023", state: "Karnataka" }
    assert_response :success
    data = response.parsed_body["data"]
    assert_equal "mismatch", data["status"]
    assert_equal ["Tamil Nadu"], data["expected_states"]
  end

  test "a PIN lookup fills in state and city without requiring sign-in" do
    get "/api/v1/address_metadata/pin_lookup", params: { country: "IN", pin: "560001" }

    assert_response :success
    assert_equal({ "status" => "found", "pin" => "560001", "state" => "Karnataka", "city" => "Bengaluru", "states" => ["Karnataka"] },
                 response.parsed_body["data"])
  end

  test "a delivery estimate gives the standard timing for a mainland PIN" do
    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "560001" }

    assert_response :success
    data = response.parsed_body["data"]
    assert data["serviceable"]
    assert_equal "3-5 business days", data["delivery_days"]
    assert_equal "Karnataka", data["state"]
  end

  test "a delivery estimate gives the remote timing for a remote-zone PIN" do
    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "194101" }

    assert_response :success
    data = response.parsed_body["data"]
    assert data["serviceable"]
    assert_equal "5-8 business days", data["delivery_days"]
  end

  test "a delivery estimate says no for a PIN the store can't deliver to or one that isn't valid" do
    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "999999" }
    assert_response :success
    assert_not response.parsed_body["data"]["serviceable"]

    get "/api/v1/address_metadata/delivery_estimate", params: { pin: "64" }
    assert_response :success
    assert_not response.parsed_body["data"]["serviceable"]
    assert_match(/6-digit/, response.parsed_body["data"]["message"])
  end

  test "returns unknown rather than an error for incomplete input" do
    get "/api/v1/address_metadata/pin_check", params: { pin: "64" }
    assert_response :success
    assert_equal "unknown", response.parsed_body["data"]["status"]
  end
end

class GstPinMismatchWarningTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
  end

  def calc(state:, zip:)
    GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org,
                            address: { "state" => state, "zip_code" => zip, "country" => "IN" })
  end

  test "a mismatch is recorded but the selected state stays the place of supply" do
    details = calc(state: "Karnataka", zip: "641023").details
    assert_includes details[:warnings], "place_of_supply_pin_mismatch"
    assert_equal "Karnataka", details[:place_of_supply]
    assert_equal({ pin: "641023", listed_states: ["Tamil Nadu"] }, details[:pin_state_check])
  end

  test "no warning when the PIN matches or can't be checked" do
    assert_not_includes calc(state: "Tamil Nadu", zip: "641023").details[:warnings], "place_of_supply_pin_mismatch"
    assert_not_includes calc(state: "Tamil Nadu", zip: "999999").details[:warnings], "place_of_supply_pin_mismatch"
    assert_nil calc(state: "Tamil Nadu", zip: "641023").details[:pin_state_check]
  end
end
