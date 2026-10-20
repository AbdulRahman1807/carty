# frozen_string_literal: true

class MigrateUsersToStoreScopedIdentity < ActiveRecord::Migration[8.0]
  def up
    # 1. Pre-migration integrity check:
    # Ensure there are no active duplicate emails within the same organization
    duplicate_emails = execute(<<-SQL.squish)
      SELECT org_id, LOWER(email_address) AS email, COUNT(*) AS count
      FROM users
      WHERE deleted_at IS NULL
      GROUP BY org_id, LOWER(email_address)
      HAVING COUNT(*) > 1
    SQL

    if duplicate_emails.any?
      details = duplicate_emails.map { |r| "org_id=#{r['org_id']}, email=#{r['email']}, count=#{r['count']}" }.join("; ")
      raise StandardError, "Cannot migrate: Duplicate email addresses exist within the same organization: #{details}"
    end

    # Ensure there are no active duplicate non-empty phone numbers within the same organization
    duplicate_phones = execute(<<-SQL.squish)
      SELECT org_id, phone_number, COUNT(*) AS count
      FROM users
      WHERE deleted_at IS NULL AND phone_number IS NOT NULL AND phone_number != ''
      GROUP BY org_id, phone_number
      HAVING COUNT(*) > 1
    SQL

    if duplicate_phones.any?
      details = duplicate_phones.map { |r| "org_id=#{r['org_id']}, phone=#{r['phone_number']}, count=#{r['count']}" }.join("; ")
      raise StandardError, "Cannot migrate: Duplicate phone numbers exist within the same organization: #{details}"
    end

    # 2. Drop global unique indexes
    remove_index :users, :email_address, if_exists: true
    remove_index :users, :phone_number, if_exists: true

    # 3. Add store-scoped unique indexes (scoped to org_id, excluding soft-deleted accounts)
    add_index :users, [:org_id, :email_address],
              unique: true,
              name: "index_users_on_org_id_and_email_address",
              where: "deleted_at IS NULL"

    add_index :users, [:org_id, :phone_number],
              unique: true,
              name: "index_users_on_org_id_and_phone_number",
              where: "deleted_at IS NULL AND phone_number IS NOT NULL AND phone_number != ''"
  end

  def down
    # 1. Pre-rollback integrity check:
    # Check if there are duplicate emails across all organizations before re-enforcing global uniqueness
    duplicate_emails = execute(<<-SQL.squish)
      SELECT LOWER(email_address) AS email, COUNT(*) AS count
      FROM users
      WHERE deleted_at IS NULL
      GROUP BY LOWER(email_address)
      HAVING COUNT(*) > 1
    SQL

    if duplicate_emails.any?
      details = duplicate_emails.map { |r| "email=#{r['email']}, count=#{r['count']}" }.join("; ")
      raise StandardError, "Cannot rollback to global unique constraint: cross-organization duplicate emails exist: #{details}"
    end

    duplicate_phones = execute(<<-SQL.squish)
      SELECT phone_number, COUNT(*) AS count
      FROM users
      WHERE deleted_at IS NULL AND phone_number IS NOT NULL AND phone_number != ''
      GROUP BY phone_number
      HAVING COUNT(*) > 1
    SQL

    if duplicate_phones.any?
      details = duplicate_phones.map { |r| "phone=#{r['phone_number']}, count=#{r['count']}" }.join("; ")
      raise StandardError, "Cannot rollback to global unique constraint: cross-organization duplicate phones exist: #{details}"
    end

    # 2. Drop store-scoped indexes
    remove_index :users, name: "index_users_on_org_id_and_email_address", if_exists: true
    remove_index :users, name: "index_users_on_org_id_and_phone_number", if_exists: true

    # 3. Restore global unique indexes
    add_index :users, :email_address, unique: true, if_not_exists: true
    add_index :users, :phone_number, unique: true, if_not_exists: true
  end
end
