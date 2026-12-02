# frozen_string_literal: true

# lib/tasks/store.rake
# Deployment setup and administration bootstrap tasks for single-store client instances.

namespace :store do
  desc "Bootstrap or update the store owner account securely (an owner can then invite the rest of the team)"
  task bootstrap_admin: :environment do
    email = ENV["ADMIN_EMAIL"]&.strip&.downcase
    password = ENV["ADMIN_PASSWORD"]&.strip
    name = ENV["ADMIN_NAME"]&.strip || "Store Owner"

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
    user.role = :owner
    user.organization = store
    user.password = password
    user.password_confirmation = password
    user.email_verified_at = Time.current

    if user.save
      puts "Successfully bootstrapped store owner:"
      puts "  Email:    #{user.email_address}"
      puts "  Name:     #{user.name}"
      puts "  Role:     #{user.role}"
      puts "  Store:    #{store.name} (#{store.slug})"
      puts "  Verified: #{user.email_verified?}"
    else
      abort "Failed to save store owner: #{user.errors.full_messages.join(', ')}"
    end
  end

  desc "Create this deployment's store (STORE_SLUG, STORE_NAME) if it doesn't exist yet"
  task setup: :environment do
    store = Organization.provision!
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

  desc "Apply a theme file (config/themes/<name>.json, or a path) to the store"
  task :apply_theme, [:name] => :environment do |_t, args|
    name = args[:name].presence or abort('Usage: bin/rails "store:apply_theme[acme]"')
    store = Organization.current_store
    theme = StoreTheme.load(name)
    StoreTheme.apply!(store, theme)
    puts "Applied #{StoreTheme.path_for(name)} to #{store.name} (#{store.slug}): #{theme.keys.join(', ')}"
  rescue StoreTheme::InvalidTheme, ActiveRecord::RecordInvalid => e
    abort("store:apply_theme failed: #{e.message}")
  end

  desc "Write the store's current theme to config/themes/<name>.json"
  task :export_theme, [:name] => :environment do |_t, args|
    name = args[:name].presence or abort('Usage: bin/rails "store:export_theme[acme]"')
    path = StoreTheme::THEMES_DIR.join("#{name}.json")
    FileUtils.mkdir_p(path.dirname)
    path.write("#{JSON.pretty_generate(StoreTheme.export(Organization.current_store))}\n")
    puts "Wrote #{path}"
  end

  # Images uploaded before responsive images existed have no resized versions yet; without this
  # they are made one by one as shoppers first view them. Safe to run again.
  desc "Queue the responsive versions (AVIF, WebP, fallback) of every product, category and branding image"
  task generate_image_versions: :environment do
    count = 0
    ResponsiveImage::ATTACHMENTS.each_key do |record_type, name|
      ActiveStorage::Attachment.where(record_type: record_type, name: name).find_each do |attachment|
        ImageVariantsJob.perform_later(attachment)
        count += 1
      end
    end
    puts "Queued responsive versions for #{count} image(s)."
  end

  desc "Check everything a store needs before taking real orders (exits non-zero on failures)"
  task launch_check: :environment do
    store = Organization.current_store
    items = LaunchChecklist.for(store)
    puts "Launch checklist for #{store.name} (#{store.slug}):"
    marks = { "ok" => "OK  ", "warn" => "WARN", "fail" => "FAIL" }
    items.each { |i| puts "  #{marks[i.status]}  #{i.label}: #{i.detail}" }
    abort("store:launch_check: #{items.count { |i| i.status == 'fail' }} item(s) must be fixed before launch") unless LaunchChecklist.ready?(items)
    puts "Ready to launch#{items.any? { |i| i.status == 'warn' } ? ' (review the warnings above)' : ''}."
  end
end
