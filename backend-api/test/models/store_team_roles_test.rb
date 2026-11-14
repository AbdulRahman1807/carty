require "test_helper"

class StoreTeamRolesTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @owner = users(:admin)
    @staff = users(:staff)
  end

  test "owners and staff are the store team; customers aren't" do
    assert @owner.store_team_of?(@org)
    assert @owner.owner_of?(@org)
    assert @staff.store_team_of?(@org)
    assert_not @staff.owner_of?(@org)
    assert_not users(:customer).store_team?
    assert_equal [@owner, @staff].sort, User.store_team.where(org_id: @org.id).to_a.sort
  end

  test "the database only accepts known roles" do
    error = assert_raises(ActiveRecord::StatementInvalid) { User.where(id: @staff.id).update_all("role = 'admin'") }
    assert_match "users_role_check", error.message
  end

  test "the store's only owner can't be demoted, deleted or have their account removed" do
    @owner.role = "staff"
    assert_not @owner.save
    assert_includes @owner.errors[:role], "can't be changed: the store must always have an owner"

    @owner.reload
    assert_not @owner.destroy
    assert User.exists?(@owner.id)

    assert_not @owner.anonymize_and_delete!("password123")
    assert_match "only owner", @owner.errors.full_messages.to_sentence
    assert_not @owner.reload.deleted?
  end

  test "an owner can step down once another owner exists" do
    @staff.update!(role: "owner")
    assert @owner.update(role: "staff")
    assert_not @staff.update(role: "staff"), "the remaining owner is now the last one"
  end
end
