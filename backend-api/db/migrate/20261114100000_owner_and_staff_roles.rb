# The store team is now an owner (everything, including settings, money and the team) and
# staff (day-to-day catalogue, orders and returns). The old "admin" accounts become owners;
# "manager" and "user" were never used by the app and map to staff and customer.
class OwnerAndStaffRoles < ActiveRecord::Migration[8.0]
  def up
    execute "UPDATE users SET role = 'owner' WHERE role = 'admin'"
    execute "UPDATE users SET role = 'staff' WHERE role = 'manager'"
    execute "UPDATE users SET role = 'customer' WHERE role = 'user' OR role IS NULL"

    change_table :users, bulk: true do |t|
      t.change_default :role, from: nil, to: "customer"
      t.change_null :role, false
      t.check_constraint "role IN ('owner', 'staff', 'customer')", name: "users_role_check"
      t.index [:org_id, :role]
      # Team invitations: an invited member sets their own password from the emailed link.
      t.datetime :invited_at
      t.datetime :invitation_accepted_at
    end
  end

  def down
    change_table :users, bulk: true do |t|
      t.remove :invitation_accepted_at, :invited_at
      t.remove_index [:org_id, :role]
      t.remove_check_constraint name: "users_role_check"
      t.change_null :role, true
      t.change_default :role, from: "customer", to: nil
    end

    execute "UPDATE users SET role = 'admin' WHERE role = 'owner'"
    execute "UPDATE users SET role = 'manager' WHERE role = 'staff'"
  end
end
