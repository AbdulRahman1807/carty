# frozen_string_literal: true

require "csv"

# What India Post's directory says about an Indian PIN code:
# - check: an ADVISORY comparison with the state the customer selected. The selected state is
#   the place of supply for GST and is never changed or overridden here; this only tells the
#   customer (and the order record) when India Post lists their PIN under a different state.
# - place_for: the state and city (the PIN's district) to fill into an empty address form, when
#   the directory lists the PIN under exactly one of each. The customer can still change them.
#
# Data: config/india_pin_states.json, generated from India Post's All India Pincode Directory
# (data.gov.in, Government Open Data License) by `bin/rails address_metadata:build_in_pin_states`.
# Being conservative is deliberate:
#   - a PIN the directory lists under several states matches any of them;
#   - a PIN missing from the directory (e.g. created after the snapshot) is "unknown", not a mismatch;
#   - an unrecognised state, a malformed PIN, or a non-Indian address is "unknown".
class PinStateLookup
  DATA_PATH = Rails.root.join("config/india_pin_states.json")

  # The directory predates some reorganisations and abbreviates or misspells a few names.
  # Map them onto the GST state list (GstCalculator::STATE_CODES).
  STATE_NAME_FIXES = {
    "Andaman and Nico.In." => "Andaman and Nicobar Islands",
    "Chattisgarh" => "Chhattisgarh",
    "Dadra and Nagar Hav." => "Dadra and Nagar Haveli and Daman and Diu", # merged 2020
    "Daman and Diu" => "Dadra and Nagar Haveli and Daman and Diu",
    "Megalaya" => "Meghalaya",
    "Pondicherry" => "Puducherry",
  }.freeze
  # Ladakh became a separate UT (GST state code 38) in 2019; the directory still files its
  # post offices under Jammu and Kashmir, so they are identified by district.
  LADAKH_DISTRICTS = %w[LEH KARGIL].freeze
  # Puducherry's districts are enclaves inside other states and the directory files them under
  # the surrounding state (Yanam: Andhra Pradesh, Mahe: Kerala, Karaikal/Pondicherry: Tamil
  # Nadu). Their PINs accept Puducherry as well as the listed state, so neither is flagged.
  PUDUCHERRY_DISTRICTS = %w[PONDICHERRY PUDUCHERRY KARAIKAL MAHE YANAM].freeze
  # The city to fill in where the directory's district isn't what people write: Mumbai's two
  # districts (one misspelt upstream) are Mumbai, and Delhi's districts are all Delhi.
  CITY_FOR_DISTRICT = { "Mumbai Subueban" => "Mumbai", "Mumbai Suburban" => "Mumbai" }.freeze
  CITY_FOR_STATE = { "Delhi" => "Delhi" }.freeze

  Result = Struct.new(:status, :pin, :selected_state, :expected_states, keyword_init: true) do
    def mismatch? = status == "mismatch"
    def as_json(*) = to_h.transform_keys(&:to_s)
  end

  # status "found" or "unknown"; state and city are nil unless the directory is unambiguous.
  Place = Struct.new(:status, :pin, :state, :city, :states, keyword_init: true) do
    def as_json(*) = to_h.transform_keys(&:to_s)
  end

  class << self
    def check(pin:, state:, country: "IN")
      pin = pin.to_s.gsub(/\s+/, "")
      selected = GstCalculator.normalize_state(state)
      unknown = Result.new(status: "unknown", pin: pin, selected_state: selected, expected_states: [])
      return unknown unless country.to_s.strip.upcase.presence.in?([nil, "IN"])
      return unknown unless pin.match?(/\A[1-9]\d{5}\z/) && selected

      expected = states_for(pin)
      return unknown if expected.empty?

      status = expected.any? { |s| s.casecmp?(selected) } ? "match" : "mismatch"
      Result.new(status: status, pin: pin, selected_state: selected, expected_states: expected)
    end

    def states_for(pin)
      index.fetch(pin.to_s, [])
    end

    def place_for(pin:, country: "IN")
      pin = pin.to_s.gsub(/\s+/, "")
      states = country.to_s.strip.upcase.presence.in?([nil, "IN"]) && pin.match?(/\A[1-9]\d{5}\z/) ? states_for(pin) : []
      return Place.new(status: "unknown", pin: pin, states: []) if states.empty?

      state = states.first if states.one?
      districts = district_index.fetch(pin, [])
      city = CITY_FOR_STATE[state] || (CITY_FOR_DISTRICT.fetch(districts.first, districts.first) if districts.one?)
      Place.new(status: "found", pin: pin, states: states, state: state, city: city)
    end

    def metadata
      data["_metadata"] || {}
    end

    def reload!
      @data = @index = @district_index = nil
    end

    # Builds the committed data file's content from the directory CSV (an IO or path).
    # Raises if a state name can't be mapped, so a changed upstream file fails loudly.
    def build_from_csv(source, source_url: nil, source_last_modified: nil)
      known = GstCalculator::STATE_CODES.values
      by_state = Hash.new { |h, k| h[k] = Set.new }
      by_district = Hash.new { |h, state| h[state] = Hash.new { |d, name| d[name] = Set.new } }
      rows = 0
      # The upstream file has a few invalid UTF-8 bytes in office names; only PIN, state and
      # district are used, so bad bytes are replaced rather than failing the whole build.
      raw = source.respond_to?(:read) ? source.read : File.binread(source)
      text = raw.dup.force_encoding(Encoding::UTF_8).scrub("?").delete_prefix("\uFEFF")
      CSV.parse(text, headers: true).each do |row|
        pin = row["Pincode"].to_s.strip
        next unless pin.match?(/\A[1-9]\d{5}\z/)

        rows += 1
        states = canonical_states(row["StateName"], row["District"])
        unmapped = states - known
        raise ArgumentError, "Unmapped state #{unmapped.first.inspect} for PIN #{pin}" if unmapped.any?

        district = district_name(row["District"])
        states.each do |state|
          by_state[state] << pin.to_i
          by_district[state][district] << pin.to_i if district
        end
      end
      raise ArgumentError, "No PIN rows found; is this the All India Pincode Directory CSV?" if rows.zero?

      pins = by_state.values.reduce(Set.new, :|)
      per_pin = Hash.new(0)
      by_state.each_value { |set| set.each { |p| per_pin[p] += 1 } }
      {
        "_metadata" => {
          "source" => "India Post, All India Pincode Directory (data.gov.in)",
          "source_url" => source_url,
          "source_last_modified" => source_last_modified,
          "license" => "Government Open Data License - India (GODL)",
          "generated_at" => Time.current.utc.iso8601,
          "post_office_rows" => rows,
          "pins" => pins.size,
          "multi_state_pins" => per_pin.count { |_, n| n > 1 },
          "usage" => "Advisory, and for filling in empty address fields: never overrides what the customer chose.",
        }.compact,
        "states" => by_state.keys.sort.index_with { |s| by_state[s].to_a.sort },
        "districts" => by_district.keys.sort.index_with { |s| by_district[s].keys.sort.index_with { |d| by_district[s][d].to_a.sort } },
      }
    end

    # "BANGALORE URBAN" -> "Bangalore Urban"; nil for a blank district.
    def district_name(raw)
      raw.to_s.strip.squeeze(" ").downcase.gsub(/\b\p{L}/, &:upcase).presence
    end

    def canonical_states(state_name, district)
      district = district.to_s.strip.upcase
      return ["Ladakh"] if LADAKH_DISTRICTS.include?(district)

      name = state_name.to_s.strip
      listed = STATE_NAME_FIXES.fetch(name, name)
      PUDUCHERRY_DISTRICTS.include?(district) ? [listed, "Puducherry"].uniq : [listed]
    end

    private

    def data
      @data ||= File.exist?(DATA_PATH) ? JSON.parse(File.read(DATA_PATH)) : {}
    end

    def index
      @index ||= (data["states"] || {}).each_with_object(Hash.new { |h, k| h[k] = [] }) do |(state, pins), idx|
        pins.each { |p| idx[p.to_s] << state }
      end.then { |h| h.default_proc = nil; h.transform_values(&:freeze).freeze }
    end

    # PIN -> the districts its post offices are in (one name once, whichever state lists it).
    def district_index
      @district_index ||= (data["districts"] || {}).each_with_object(Hash.new { |h, k| h[k] = [] }) do |(_state, districts), idx|
        districts.each { |name, pins| pins.each { |p| idx[p.to_s] |= [name] } }
      end.then { |h| h.default_proc = nil; h.transform_values(&:freeze).freeze }
    end
  end
end
