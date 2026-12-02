# app/controllers/api/v1/address_metadata_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class AddressMetadataController < ApplicationController
      include ResponseRenderingConcern
      allow_unauthenticated_access

      # GET /api/v1/address_metadata
      def index
        store = Organization.current_store
        countries = AddressMetadata.all_countries(store).map do |c|
          {
            code: c[:code],
            name: c[:name],
            phone_code: c[:phone_code],
            postal_label: c[:postal_label],
            postal_required: c[:postal_required],
            subdivision_type: c[:subdivision_type],
            subdivision_label: c[:subdivision_label],
            subdivision_required: c[:subdivision_required],
            delivery_supported: c[:delivery_supported],
          }
        end

        render_success(
          countries,
          nil,
          "Address metadata retrieved successfully"
        )
      end

      # GET /api/v1/address_metadata/:id
      def show
        store = Organization.current_store
        code = params[:id].to_s.strip.upcase
        country = AddressMetadata.for_country(code, store)

        payload = {
          code: country[:code],
          name: country[:name],
          phone_code: country[:phone_code],
          phone_placeholder: country[:phone_placeholder],
          postal_label: country[:postal_label],
          postal_placeholder: country[:postal_placeholder],
          postal_required: country[:postal_required],
          subdivision_type: country[:subdivision_type],
          subdivision_label: country[:subdivision_label],
          subdivision_required: country[:subdivision_required],
          delivery_supported: country[:delivery_supported],
          subdivisions: country[:subdivisions] || [],
        }

        render_success(
          payload,
          nil,
          "Country address metadata retrieved successfully"
        )
      end

      # GET /api/v1/address_metadata/cities?country=IN&state=Maharashtra
      def cities
        country_code = params[:country].to_s.strip.upcase
        state_name = params[:state].to_s.strip

        popular_cities = fetch_known_cities(country_code, state_name)

        render_success(
          popular_cities,
          nil,
          "City suggestions retrieved"
        )
      end

      # GET /api/v1/address_metadata/pin_check?country=IN&pin=560001&state=Karnataka
      # Advisory only: says whether India Post lists the PIN under the selected state. The
      # customer's selected state is never changed; "unknown" means "nothing to say".
      def pin_check
        result = PinStateLookup.check(pin: params[:pin], state: params[:state], country: params[:country].presence || "IN")
        render_success(result.as_json, nil, "PIN check completed")
      end

      # GET /api/v1/address_metadata/pin_lookup?country=IN&pin=560001
      # The state and city India Post lists for a PIN, for filling in an empty address form (each
      # is null when the directory lists the PIN under more than one, or doesn't list it).
      def pin_lookup
        place = PinStateLookup.place_for(pin: params[:pin], country: params[:country].presence || "IN")
        render_success(place.as_json, nil, "PIN lookup completed")
      end

      # GET /api/v1/address_metadata/delivery_estimate?pin=560001
      # Whether the store delivers to a PIN and in how many days, for the product page. The state
      # comes from the India Post directory; a PIN it doesn't list, or lists under several states,
      # gets the standard timing (the fee and any remote-area surcharge are settled at checkout).
      def delivery_estimate
        pin = params[:pin].to_s.gsub(/\s+/, "")
        store = Organization.current_store
        place = PinStateLookup.place_for(pin: pin)
        address = { "zip_code" => pin, "country" => "IN", "state" => place.state }.compact
        result = ShippingCalculator.calculate(subtotal: 0, address: address, organization: store)

        render_success(
          {
            pin: pin,
            serviceable: result.serviceable,
            message: result.error_message,
            delivery_days: result.estimated_delivery_days,
            delivery_label: result.estimated_delivery_label,
            state: place.state,
            city: place.city,
          },
          nil,
          "Delivery estimate retrieved"
        )
      end

      # GET /api/v1/address_metadata/autocomplete?q=Koramangala&country=IN
      def autocomplete
        query = params[:q].presence || params[:query].presence
        country_code = params[:country].to_s.strip.upcase.presence || "IN"
        session_token = params[:session_token]

        suggestions = AddressIntelligence.autocomplete(
          query,
          country_code: country_code,
          session_token: session_token,
          store: Organization.current_store
        )

        render_success(
          suggestions,
          nil,
          "Address autocomplete suggestions retrieved"
        )
      end

      # POST /api/v1/address_metadata/validate
      def validate
        raw_address = if params[:address].is_a?(ActionController::Parameters)
          params[:address].to_unsafe_h
        elsif params[:address].is_a?(Hash)
          params[:address]
        else
          params.to_unsafe_h.slice("address", "address_line_1", "address_line_2", "landmark", "city", "state", "postal_code", "zip_code", "country", "full_name", "phone_number")
        end

        result = AddressIntelligence.validate_and_standardize(
          raw_address,
          Organization.current_store
        )

        render_success(
          result.to_h,
          nil,
          "Address intelligence evaluation completed"
        )
      end

      private

      def fetch_known_cities(country, state)
        if country == "IN"
          indian_cities_by_state(state)
        else
          # International default popular cities for quick selection
          international_major_cities(country)
        end
      end

      def indian_cities_by_state(state)
        state_map = {
          "Andhra Pradesh" => ["Visakhapatnam", "Vijayawada", "Guntur", "Nellore", "Kurnool", "Tirupati", "Rajahmundry", "Kakinada"],
          "Arunachal Pradesh" => ["Itanagar", "Naharlagun", "Tawang", "Pasighat", "Ziro", "Bomdila"],
          "Assam" => ["Guwahati", "Silchar", "Dibrugarh", "Jorhat", "Nagaon", "Tinsukia", "Tezpur"],
          "Bihar" => ["Patna", "Gaya", "Bhagalpur", "Muzaffarpur", "Purnia", "Darbhanga", "Bihar Sharif"],
          "Chandigarh" => ["Chandigarh"],
          "Chhattisgarh" => ["Raipur", "Bhilai", "Bilaspur", "Korba", "Durg", "Rajnandgaon"],
          "Delhi" => ["New Delhi", "North Delhi", "South Delhi", "West Delhi", "East Delhi", "Dwarka", "Rohini"],
          "Goa" => ["Panaji", "Margao", "Vasco da Gama", "Mapusa", "Ponda"],
          "Gujarat" => ["Ahmedabad", "Surat", "Vadodara", "Rajkot", "Bhavnagar", "Jamnagar", "Gandhinagar", "Junagadh"],
          "Haryana" => ["Gurugram", "Faridabad", "Panipat", "Ambala", "Karnal", "Hisar", "Rohtak", "Panchkula"],
          "Himachal Pradesh" => ["Shimla", "Dharamshala", "Solan", "Mandi", "Kullu", "Manali"],
          "Jammu and Kashmir" => ["Srinagar", "Jammu", "Anantnag", "Baramulla", "Udhampur"],
          "Jharkhand" => ["Ranchi", "Jamshedpur", "Dhanbad", "Bokaro", "Deoghar", "Hazaribagh"],
          "Karnataka" => ["Bengaluru", "Mysuru", "Hubballi", "Mangaluru", "Belagavi", "Davanagere", "Ballari", "Shimoga"],
          "Kerala" => ["Thiruvananthapuram", "Kochi", "Kozhikode", "Kollam", "Thrissur", "Alappuzha", "Palakkad", "Kannur"],
          "Ladakh" => ["Leh", "Kargil"],
          "Madhya Pradesh" => ["Indore", "Bhopal", "Jabalpur", "Gwalior", "Ujjain", "Sagar", "Dewas"],
          "Maharashtra" => ["Mumbai", "Pune", "Nagpur", "Thane", "Nashik", "Chhatrapati Sambhajinagar", "Solapur", "Navi Mumbai", "Kolhapur"],
          "Manipur" => ["Imphal", "Thoubal", "Bishnupur", "Churachandpur"],
          "Meghalaya" => ["Shillong", "Tura", "Jowai", "Nongpoh"],
          "Mizoram" => ["Aizawl", "Lunglei", "Champhai", "Serchhip"],
          "Nagaland" => ["Kohima", "Dimapur", "Mokokchung", "Tuensang"],
          "Odisha" => ["Bhubaneswar", "Cuttack", "Rourkela", "Berhampur", "Sambalpur", "Puri", "Balasore"],
          "Puducherry" => ["Puducherry", "Karaikal", "Mahe", "Yanam"],
          "Punjab" => ["Ludhiana", "Amritsar", "Jalandhar", "Patiala", "Bathinda", "Mohali", "Pathankot"],
          "Rajasthan" => ["Jaipur", "Jodhpur", "Kota", "Bikaner", "Ajmer", "Udaipur", "Bhilwara", "Alwar"],
          "Sikkim" => ["Gangtok", "Namchi", "Gyalshing", "Mangan"],
          "Tamil Nadu" => ["Chennai", "Coimbatore", "Madurai", "Tiruchirappalli", "Salem", "Tirunelveli", "Tiruppur", "Vellore", "Erode"],
          "Telangana" => ["Hyderabad", "Warangal", "Nizamabad", "Karimnagar", "Khammam", "Ramagundam"],
          "Tripura" => ["Agartala", "Udaipur", "Dharmanagar", "Kailasahar"],
          "Uttar Pradesh" => ["Lucknow", "Kanpur", "Varanasi", "Noida", "Greater Noida", "Agra", "Prayagraj", "Ghaziabad", "Meerut", "Bareilly", "Aligarh"],
          "Uttarakhand" => ["Dehradun", "Haridwar", "Roorkee", "Haldwani", "Rishikesh", "Nainital"],
          "West Bengal" => ["Kolkata", "Howrah", "Siliguri", "Durgapur", "Asansol", "Bardhaman", "Kharagpur"],
        }

        matched_key = state_map.keys.find { |k| k.casecmp?(state) }
        matched_key ? state_map[matched_key] : []
      end

      def international_major_cities(country)
        case country
        when "US" then ["New York", "Los Angeles", "Chicago", "Houston", "Phoenix", "San Francisco", "Seattle", "Austin", "Boston"]
        when "CA" then ["Toronto", "Montreal", "Vancouver", "Calgary", "Ottawa", "Edmonton", "Winnipeg"]
        when "GB" then ["London", "Manchester", "Birmingham", "Edinburgh", "Glasgow", "Bristol", "Leeds"]
        when "AU" then ["Sydney", "Melbourne", "Brisbane", "Perth", "Adelaide", "Canberra", "Gold Coast"]
        when "DE" then ["Berlin", "Munich", "Frankfurt", "Hamburg", "Cologne", "Stuttgart", "Düsseldorf"]
        when "FR" then ["Paris", "Lyon", "Marseille", "Toulouse", "Nice", "Nantes", "Strasbourg"]
        when "SG" then ["Singapore"]
        when "AE" then ["Dubai", "Abu Dhabi", "Sharjah", "Ajman", "Ras Al Khaimah"]
        when "JP" then ["Tokyo", "Osaka", "Kyoto", "Yokohama", "Nagoya", "Fukuoka", "Sapporo"]
        else []
        end
      end
    end
  end
end
