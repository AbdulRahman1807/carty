require "test_helper"

class UserTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
  end

  test "valid user can be created" do
    user = User.new(
      email_address: "newuser@cartyshop.store",
      password: "password123",
      password_confirmation: "password123",
      role: :customer,
      organization: @org
    )
    assert user.valid?
  end

  test "requires an organization" do
    user = User.new(
      email_address: "noorg@example.com",
      password: "password123",
      role: :customer
    )
    assert_not user.valid?
    assert_includes user.errors[:organization], "must exist"
  end

  test "enforces unique email address" do
    existing_user = users(:customer)
    duplicate_user = User.new(
      email_address: existing_user.email_address,
      password: "password123",
      role: :customer,
      organization: @org
    )
    assert_not duplicate_user.valid?
    assert_includes duplicate_user.errors[:email_address], "is already in use"
  end

  test "normalizes email address by trimming and downcasing" do
    user = User.create!(
      email_address: "  UPPERCASE@EXAMPLE.COM  ",
      password: "password123",
      password_confirmation: "password123",
      role: :customer,
      organization: @org
    )
    assert_equal "uppercase@example.com", user.email_address
  end

  test "rejects passwords shorter than 8 characters" do
    user = User.new(
      email_address: "shortpwd@cartyshop.store",
      password: "short",
      password_confirmation: "short",
      role: :customer,
      organization: @org
    )
    assert_not user.valid?
    assert_includes user.errors[:password], "is too short (minimum is 8 characters)"
  end
end
