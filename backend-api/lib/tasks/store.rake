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
end
