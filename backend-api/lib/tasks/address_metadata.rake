# frozen_string_literal: true

namespace :address_metadata do
  desc "Verify integrity and syntax of config/address_metadata.json"
  task verify: :environment do
    path = Rails.root.join("config/address_metadata.json")
    unless File.exist?(path)
      puts "❌ Error: config/address_metadata.json not found!"
      exit 1
    end

    begin
      data = JSON.parse(File.read(path))
    rescue JSON::ParserError => e
      puts "❌ Error: Invalid JSON syntax in config/address_metadata.json: #{e.message}"
      exit 1
    end

    errors = []
    countries = data.reject { |k, _| k.to_s.start_with?("_") }

    countries.each do |code, item|
      errors << "[#{code}] Missing 'name'" if item["name"].blank?
      errors << "[#{code}] Missing 'code'" if item["code"].blank?

      if item["postal_regex"].present?
        begin
          Regexp.new(item["postal_regex"])
        rescue RegexpError => e
          errors << "[#{code}] Invalid postal_regex: #{e.message}"
        end
      end

      if item["phone_regex"].present?
        begin
          Regexp.new(item["phone_regex"])
        rescue RegexpError => e
          errors << "[#{code}] Invalid phone_regex: #{e.message}"
        end
      end
    end

    if errors.any?
      puts "❌ Verification failed with #{errors.count} issue(s):"
      errors.each { |err| puts "  - #{err}" }
      exit 1
    else
      puts "✅ config/address_metadata.json is structurally sound!"
      puts "   Total countries verified: #{countries.count}"
      puts "   Licensing & Attribution: #{data.dig('_metadata', 'licensing') || 'Documented'}"
    end
  end

  desc "Display statistics for loaded international address metadata"
  task stats: :environment do
    dataset = AddressMetadata.dataset
    supported = AddressMetadata.supported_delivery_countries

    puts "=================================================="
    puts " Carty International Address Metadata Statistics"
    puts "=================================================="
    puts "Total countries loaded: #{dataset.count}"
    puts "Active delivery destinations: #{supported.join(', ')}"
    puts "--------------------------------------------------"
    printf "%-6s | %-25s | %-12s | %-10s\n", "Code", "Country", "Subdivisions", "Delivery"
    puts "--------------------------------------------------"
    dataset.values.sort_by { |c| [supported.include?(c[:code]) ? 0 : 1, c[:name]] }.each do |c|
      is_deliv = supported.include?(c[:code]) ? "Yes" : "No"
      printf "%-6s | %-25s | %-12d | %-10s\n", c[:code], c[:name][0..24], c[:subdivisions].count, is_deliv
    end
    puts "=================================================="
  end

  desc "Reload address metadata cache in running environment"
  task reload: :environment do
    AddressMetadata.reload!
    puts "✅ Address metadata reloaded. Total countries: #{AddressMetadata.dataset.count}"
  end

  # Regenerates config/india_pin_states.json (PIN to state and district) from India Post's
  # All India Pincode Directory CSV. Download the CSV yourself (no account needed):
  #   https://www.data.gov.in/catalog/all-india-pincode-directory
  # then: bin/rails "address_metadata:build_in_pin_states[/path/to/Pincode.csv]"
  # Optional env: SOURCE_URL, SOURCE_LAST_MODIFIED (recorded in the file's _metadata).
  desc "Build config/india_pin_states.json from the India Post pincode directory CSV"
  task :build_in_pin_states, [:csv_path] => :environment do |_t, args|
    path = args[:csv_path].presence or abort("Usage: bin/rails \"address_metadata:build_in_pin_states[/path/to/Pincode.csv]\"")
    abort("File not found: #{path}") unless File.exist?(path)

    built = PinStateLookup.build_from_csv(path, source_url: ENV["SOURCE_URL"].presence, source_last_modified: ENV["SOURCE_LAST_MODIFIED"].presence)
    # One state per line keeps diffs readable when the directory is refreshed.
    lines = built["states"].map { |state, pins| "    #{state.to_json}: #{pins.to_json}" }
    district_lines = built["districts"].map { |state, districts| "    #{state.to_json}: #{districts.to_json}" }
    body = +"{\n  \"_metadata\": #{JSON.pretty_generate(built['_metadata']).gsub("\n", "\n  ")},\n  \"states\": {\n"
    body << lines.join(",\n") << "\n  },\n  \"districts\": {\n"
    body << district_lines.join(",\n") << "\n  }\n}\n"
    JSON.parse(body) # sanity check
    File.write(PinStateLookup::DATA_PATH, body)
    PinStateLookup.reload!

    meta = built["_metadata"]
    puts "Wrote #{PinStateLookup::DATA_PATH} (#{File.size(PinStateLookup::DATA_PATH)} bytes)"
    puts "  #{meta['post_office_rows']} post offices, #{meta['pins']} PINs, #{built['states'].size} states/UTs, #{meta['multi_state_pins']} PINs listed under more than one state"
  end
end
