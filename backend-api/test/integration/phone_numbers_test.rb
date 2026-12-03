# frozen_string_literal: true

require "test_helper"

# An Indian mobile number is the same account however it is typed: saved as its 10 digits,
# found by sign-in with or without +91.
class PhoneNumbersTest < ActionDispatch::IntegrationTest
  test "the forms a number is typed in all become its 10 digits" do
    ["+91 98765 43210", "919876543210", "098765 43210", "98765-43210"].each do |typed|
      assert_equal "9876543210", PhoneNumber.normalize(typed), typed
    end
    assert_equal "4155550123", PhoneNumber.normalize("415-555-0123"), "other numbers keep their digits"
    assert_equal "915551234567", PhoneNumber.normalize("+91 555 123 4567"), "not an Indian mobile number: unchanged"
  end

  test "an account saved with +91 signs in with the 10-digit number, and the other way round" do
    user = users(:customer)
    user.update!(phone_number: "+91 91234 56780", password: "password123", password_confirmation: "password123")
    assert_equal "9123456780", user.reload.phone_number

    ["9123456780", "+91 91234 56780"].each do |identifier|
      post api_v1_login_url, params: { identifier: identifier, password: "password123" }, as: :json
      assert_response :success, identifier
    end
  end
end
