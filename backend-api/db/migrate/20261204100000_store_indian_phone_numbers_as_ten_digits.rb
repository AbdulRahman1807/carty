# frozen_string_literal: true

# Accounts saved "+91 98765 43210" as 919876543210, so signing in with the 10-digit number found
# nothing. Indian mobile numbers are now stored as their 10 digits (PhoneNumber); this converts
# the ones already saved, unless the store already has an account with the 10-digit number.
class StoreIndianPhoneNumbersAsTenDigits < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL.squish
      UPDATE users SET phone_number = substring(phone_number from 3)
      WHERE phone_number ~ '^91[6-9][0-9]{9}$'
        AND NOT EXISTS (
          SELECT 1 FROM users other
          WHERE other.org_id IS NOT DISTINCT FROM users.org_id
            AND other.deleted_at IS NULL
            AND other.phone_number = substring(users.phone_number from 3)
        )
    SQL
  end

  # Nothing to undo: the 10-digit form is how every number is saved from now on.
  def down; end
end
