require "test_helper"

class UserTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
  end

  test "an account needs a real email address, so throwaway strings can't open accounts" do
    ["not-an-email", "two@@example.com", "spaces in@example.com", ""].each do |address|
      user = User.new(email_address: address, password: "password123", role: :customer, organization: @org)
      assert_not user.valid?, "#{address.inspect} should be refused"
      assert user.errors.of_kind?(:email_address, :invalid), "#{address.inspect}: #{user.errors.full_messages}"
    end
  end

  test "the guest-checkout address is reserved for the store's own guest account" do
    user = User.new(email_address: "#{User::GUEST_CHECKOUT_EMAIL_PREFIX}#{@org.slug}@example.local",
                    password: "password123", role: :customer, organization: @org)
    assert_not user.valid?
    assert_includes user.errors[:email_address], "is reserved"

    guest = User.guest_checkout_for!(@org)
    assert guest.guest?
    assert_equal guest, User.guest_checkout_for!(@org), "the same account is reused"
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
