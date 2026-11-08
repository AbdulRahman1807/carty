# frozen_string_literal: true

module AddressIntelligence
  # Default zero-configuration, offline address intelligence provider.
  # Provides heuristic normalization, landmark detection, and offline locality autocompletion.
  #
  # IMPORTANT: Mock provider operates strictly without external GIS/mapping APIs.
  # It does NOT generate verified coordinates and geocode() returns nil by default
  # to prevent synthetic or centroid coordinates from being used for delivery routing.
  class MockProvider < Provider
    PIN_CENTROIDS = {
      "110" => { lat: 28.6139, lng: 77.2090, region: "Delhi NCR" },
      "121" => { lat: 28.4089, lng: 77.3178, region: "Faridabad" },
      "122" => { lat: 28.4595, lng: 77.0266, region: "Gurugram" },
      "201" => { lat: 28.5355, lng: 77.3910, region: "Noida / Ghaziabad" },
      "400" => { lat: 19.0760, lng: 72.8777, region: "Mumbai" },
      "411" => { lat: 18.5204, lng: 73.8567, region: "Pune" },
      "560" => { lat: 12.9716, lng: 77.5946, region: "Bengaluru" },
      "500" => { lat: 17.3850, lng: 78.4867, region: "Hyderabad" },
      "600" => { lat: 13.0827, lng: 80.2707, region: "Chennai" },
      "700" => { lat: 22.5726, lng: 88.3639, region: "Kolkata" },
      "380" => { lat: 23.0225, lng: 72.5714, region: "Ahmedabad" },
      "302" => { lat: 26.9124, lng: 75.7873, region: "Jaipur" },
      "682" => { lat: 9.9312, lng: 76.2673, region: "Kochi" },
      "226" => { lat: 26.8467, lng: 80.9462, region: "Lucknow" },
      "440" => { lat: 21.1458, lng: 79.0882, region: "Nagpur" },
      "800" => { lat: 25.5941, lng: 85.1376, region: "Patna" },
    }.freeze

    OFFLINE_LOCALITIES = [
      { main: "Koramangala", secondary: "Bengaluru, Karnataka, India", pin: "560034" },
      { main: "Indiranagar", secondary: "Bengaluru, Karnataka, India", pin: "560038" },
      { main: "Whitefield", secondary: "Bengaluru, Karnataka, India", pin: "560066" },
      { main: "HSR Layout", secondary: "Bengaluru, Karnataka, India", pin: "560102" },
      { main: "Jayanagar", secondary: "Bengaluru, Karnataka, India", pin: "560011" },
      { main: "Bandra West", secondary: "Mumbai, Maharashtra, India", pin: "400050" },
      { main: "Andheri East", secondary: "Mumbai, Maharashtra, India", pin: "400069" },
      { main: "Powai", secondary: "Mumbai, Maharashtra, India", pin: "400076" },
      { main: "Connaught Place", secondary: "New Delhi, Delhi, India", pin: "110001" },
      { main: "Hauz Khas", secondary: "New Delhi, Delhi, India", pin: "110016" },
      { main: "Cyber City, DLF Phase 2", secondary: "Gurugram, Haryana, India", pin: "122002" },
      { main: "Sector 62", secondary: "Noida, Uttar Pradesh, India", pin: "201309" },
      { main: "Hitec City, Madhapur", secondary: "Hyderabad, Telangana, India", pin: "500081" },
      { main: "Gachibowli", secondary: "Hyderabad, Telangana, India", pin: "500032" },
      { main: "Banjara Hills", secondary: "Hyderabad, Telangana, India", pin: "500034" },
      { main: "T. Nagar", secondary: "Chennai, Tamil Nadu, India", pin: "600017" },
      { main: "Adyar", secondary: "Chennai, Tamil Nadu, India", pin: "600020" },
      { main: "Park Street", secondary: "Kolkata, West Bengal, India", pin: "700016" },
      { main: "Salt Lake Sector V", secondary: "Kolkata, West Bengal, India", pin: "700091" },
      { main: "Kothrud", secondary: "Pune, Maharashtra, India", pin: "411038" },
      { main: "Hinjawadi Phase 1", secondary: "Pune, Maharashtra, India", pin: "411057" },
    ].freeze

    def validate_and_standardize(address_data)
      raw = (address_data || {}).stringify_keys
      country = AddressMetadata.normalize_country_code(raw["country"])
      meta = AddressMetadata.for_country(country)

      # 1. Base format and field validation check
      validator_res = AddressValidator.validate(raw)
      valid = validator_res.valid?

      # 2. Extract components
      orig_street = (raw["address"].presence || raw["address_line_1"]).to_s.strip
      orig_line_two = raw["address_line_2"].to_s.strip
      orig_landmark = raw["landmark"].to_s.strip
      orig_city = raw["city"].to_s.strip
      orig_state = raw["state"].to_s.strip
      orig_postal = (raw["postal_code"].presence || raw["zip_code"]).to_s.strip

      # 3. Landmark heuristic extraction if not explicitly provided
      detected_landmark = orig_landmark
      clean_street = orig_street
      if detected_landmark.blank? && orig_street.present?
        # Extract "Near ...", "Opposite ...", "Behind ..."
        if orig_street =~ /\b(near|opp|opposite|behind|beside|adjacent to)\s+([^,]+)/i
          detected_landmark = Regexp.last_match(0).strip
        end
      end

      # 4. Standardization
      standardized_city = orig_city.split.map(&:capitalize).join(" ")
      standardized_postal = country == "IN" ? orig_postal.gsub(/\D/, "") : orig_postal.upcase.strip

      # Match state from known subdivisions if possible
      standardized_state = orig_state
      if meta[:subdivisions].present?
        match = meta[:subdivisions].find do |sub|
          sub[:name].casecmp?(orig_state) || sub[:code].casecmp?(orig_state)
        end
        standardized_state = match[:name] if match
      end

      standardized = {
        "address_line_1" => clean_street,
        "address_line_2" => orig_line_two.presence,
        "landmark" => detected_landmark.presence,
        "city" => standardized_city,
        "state" => standardized_state,
        "postal_code" => standardized_postal,
        "country" => country,
      }.compact

      # 5. Differences calculation
      diffs = {}
      diffs[:city] = { original: orig_city, standardized: standardized_city } if orig_city != standardized_city
      diffs[:state] = { original: orig_state, standardized: standardized_state } if orig_state != standardized_state && orig_state.present?
      diffs[:postal_code] = { original: orig_postal, standardized: standardized_postal } if orig_postal != standardized_postal && orig_postal.present?
      diffs[:landmark] = { original: orig_landmark, standardized: detected_landmark } if detected_landmark.present? && orig_landmark.blank?

      # 6. Geocode coordinates (nil by default for mock provider)
      geo = geocode(standardized)

      # 7. Verdict: Mock provider cannot independently confirm an address against
      # an external postal database; it performs local heuristic verification only.
      verdict = if !valid
        :unconfirmed
      else
        :heuristic_checked
      end

      Result.new(
        valid: valid,
        verdict: verdict,
        standardized_address: standardized,
        original_address: raw,
        differences: diffs,
        geocode: geo,
        provider: name,
        metadata: {
          heuristic_landmark_detected: detected_landmark.present? && orig_landmark.blank?,
          offline_mock: true,
          geocoded: !geo.nil?,
          verified_coordinates: false,
        },
        messages: validator_res.errors,
      )
    end

    def autocomplete(query, country_code: "IN", session_token: nil)
      _ = country_code
      _ = session_token
      q = query.to_s.strip.downcase
      return [] if q.length < 2

      matches = OFFLINE_LOCALITIES.select do |loc|
        loc[:main].downcase.include?(q) || loc[:secondary].downcase.include?(q) || loc[:pin].include?(q)
      end

      matches.first(5).map do |m|
        {
          place_id: "mock_#{m[:pin]}_#{m[:main].parameterize}",
          description: "#{m[:main]}, #{m[:secondary]}",
          main_text: m[:main],
          secondary_text: m[:secondary],
          postal_code: m[:pin],
          provider: name,
        }
      end
    end

    # Geocoding is disabled by default in MockProvider to prevent synthetic
    # or coarse postal centroids from being mistaken for real dispatch coordinates.
    def geocode(address_data)
      return nil unless ENV["ENABLE_SIMULATED_GEOCODING"] == "true"

      raw = (address_data || {}).stringify_keys
      postal = (raw["postal_code"].presence || raw["zip_code"]).to_s.strip
      country = AddressMetadata.normalize_country_code(raw["country"])

      return nil unless country == "IN" && postal.present?

      prefix = postal[0..2]
      centroid = PIN_CENTROIDS[prefix]
      return nil unless centroid

      {
        latitude: centroid[:lat],
        longitude: centroid[:lng],
        accuracy: "unverified_mock_centroid",
        simulated: true,
        verified: false,
        warning: "SIMULATION ONLY: Approximate postal centroid. Not verified for delivery routing.",
      }
    end
  end
end
