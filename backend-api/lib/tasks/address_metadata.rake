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
end

