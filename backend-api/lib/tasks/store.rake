# frozen_string_literal: true

# lib/tasks/store.rake
# Deployment setup and administration bootstrap tasks for single-store client instances.

namespace :store do
  desc "Bootstrap or update a store administrator account securely"
  task bootstrap_admin: :environment do
    email = ENV["ADMIN_EMAIL"]&.strip&.downcase
    password = ENV["ADMIN_PASSWORD"]&.strip
    name = ENV["ADMIN_NAME"]&.strip || "Store Administrator"

    if email.blank? || password.blank?
      abort <<~USAGE
        Error: ADMIN_EMAIL and ADMIN_PASSWORD environment variables are required.
        Example:
          ADMIN_EMAIL="admin@clientstore.com" ADMIN_PASSWORD="SecurePassword123!" ADMIN_NAME="Jane Doe" bin/rails store:bootstrap_admin
      USAGE
    end

    if password.length < 8
      abort "Error: ADMIN_PASSWORD must be at least 8 characters long."
    end

    store = Organization.current_store

    user = User.find_by(email_address: email) || User.new(email_address: email)
    user.name = name
    user.role = :admin
    user.organization = store
    user.password = password
    user.password_confirmation = password
    user.email_verified_at = Time.current

    if user.save
      puts "Successfully bootstrapped store administrator:"
      puts "  Email:    #{user.email_address}"
      puts "  Name:     #{user.name}"
      puts "  Role:     #{user.role}"
      puts "  Store:    #{store.name} (#{store.slug})"
      puts "  Verified: #{user.email_verified?}"
    else
      abort "Failed to save administrator: #{user.errors.full_messages.join(', ')}"
    end
  end

  desc "Ensure the store record exists with configured name and slug"
  task setup: :environment do
    store = Organization.current_store
    puts "Store configured successfully:"
    puts "  ID:     #{store.id}"
    puts "  Name:   #{store.name}"
    puts "  Slug:   #{store.slug}"
    puts "  Status: #{store.status}"
  end

  # Run before handing a store to a client. Exits non-zero when checkout would be refused or
  # invoices would carry the wrong state. Never picks a state for you.
  desc "Check the store's GST registration (state, GSTIN, exemption) before launch"
  task gst_check: :environment do
    store = Organization.current_store
    configured = store.business_settings.is_a?(Hash) ? store.business_settings["gst_state"].presence : nil
    gstin = GstCalculator.gstin(store)
    problems = []

    puts "GST registration for #{store.name} (#{store.slug}):"
    if GstCalculator.gst_exempt?(store)
      puts "  Status:      exempt (not GST-registered; no GST is charged)"
    else
      puts "  gst_state:   #{configured || '(not set)'}"
      puts "  GSTIN:       #{gstin.presence || '(not set)'}"
      if GstCalculator.demo_gstin?(gstin)
        problems << "the GSTIN is the demo value #{gstin}; enter the client's own GSTIN"
      end
      if configured && GstCalculator.normalize_state(configured).nil?
        problems << "gst_state '#{configured}' is not a recognised Indian state or union territory"
      end
      seller = GstCalculator.seller_state(store)
      source = configured ? "gst_state" : "GSTIN"
      puts "  Seller state: #{seller ? "#{seller} (from #{source})" : '(unknown)'}"
      if seller.nil?
        problems << "no GST registration state: set business_settings.gst_state or legal.gstin, or mark the store gst_exempt. Checkout refuses orders until then"
      end
      gstin_state = GstCalculator.gstin_state(store)
      if configured && gstin_state && seller && !gstin_state.casecmp?(seller)
        problems << "gst_state (#{seller}) does not match the GSTIN's state (#{gstin_state})"
      end
    end

    if problems.any?
      problems.each { |p| puts "  PROBLEM: #{p}" }
      abort("store:gst_check failed")
    end
    puts "  OK"
  end
end
