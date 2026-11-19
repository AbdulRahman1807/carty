require "test_helper"

class AddressTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @other_user = users(:admin)
  end

  test "valid address is created with org_id assigned from user" do
    address = Address.new(
      user: @user,
      full_name: "Rahul Sharma",
      phone_number: "9876543210",
      address_line_1: "Flat 402, Sunshine Apts",
      address_line_2: "Bandra West",
      city: "Mumbai",
      state: "Maharashtra",
      postal_code: "400050",
      country: "IN"
    )

    assert address.valid?
    assert address.save
    assert_equal @org.id, address.org_id
    assert_equal "shipping", address.address_type
    assert_not address.is_default
  end

  test "validates required fields" do
    address = Address.new(user: @user)
    assert_not address.valid?
    assert_includes address.errors[:full_name], "can't be blank"
    assert_includes address.errors[:phone_number], "can't be blank"
    assert_includes address.errors[:address_line_1], "can't be blank"
    assert_includes address.errors[:city], "can't be blank"
    assert_includes address.errors[:state], "can't be blank"
    assert_includes address.errors[:postal_code], "can't be blank"
  end

  test "validates Indian 6-digit postal code format" do
    valid_codes = %w[400050 110001 560001 600001 700001]
    valid_codes.each do |code|
      addr = Address.new(
        user: @user, full_name: "Test", phone_number: "9876543210",
        address_line_1: "Street 1", city: "City", state: "State",
        postal_code: code
      )
      assert addr.valid?, "Pincode #{code} should be valid"
    end

    invalid_codes = ["012345", "12345", "1234567", "ABCD12", "400-050", "", nil]
    invalid_codes.each do |code|
      addr = Address.new(
        user: @user, full_name: "Test", phone_number: "9876543210",
        address_line_1: "Street 1", city: "City", state: "State",
        postal_code: code
      )
      assert_not addr.valid?, "Pincode #{code.inspect} should be invalid"
    end
  end

  test "rejects unserviceable postal codes" do
    addr = Address.new(
      user: @user, full_name: "Test", phone_number: "9876543210",
      address_line_1: "Street 1", city: "City", state: "State",
      postal_code: "999999"
    )
    assert_not addr.valid?
    assert_includes addr.errors[:postal_code], "Delivery is currently unserviceable for pincode 999999"
  end

  test "ensures single default address per user and address type" do
    addr_1 = Address.create!(
      user: @user, full_name: "User 1", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050", is_default: true
    )

    addr_2 = Address.create!(
      user: @user, full_name: "User 1", phone_number: "9876543210",
      address_line_1: "Office", city: "Mumbai", state: "Maharashtra",
      postal_code: "400051", is_default: true
    )

    assert_not addr_1.reload.is_default
    assert addr_2.reload.is_default

    # make_default! updates atomically
    addr_1.make_default!
    assert addr_1.reload.is_default
    assert_not addr_2.reload.is_default

    # Verify database level partial unique index
    assert_raises(ActiveRecord::RecordNotUnique) do
      addr_2.update_columns(is_default: true)
    end
  end

  test "to_order_snapshot creates standalone frozen hash" do
    addr = Address.create!(
      user: @user, full_name: "Rahul Sharma", phone_number: "9876543210",
      address_line_1: "Flat 402, Sunshine Apts", address_line_2: "Bandra West",
      city: "Mumbai", state: "Maharashtra", postal_code: "400050"
    )

    snapshot = addr.to_order_snapshot
    assert_equal "Rahul Sharma", snapshot["full_name"]
    assert_equal "9876543210", snapshot["phone"]
    assert_equal "Flat 402, Sunshine Apts, Bandra West", snapshot["address"]
    assert_equal "Mumbai", snapshot["city"]
    assert_equal "Maharashtra", snapshot["state"]
    assert_equal "400050", snapshot["zip_code"]
    assert_equal "IN", snapshot["country"]
  end
end
