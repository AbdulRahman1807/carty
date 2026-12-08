# frozen_string_literal: true

require "test_helper"

# BusinessSettings on its own, without a store record. The rules about what may be saved are
# checked through Organization in OrganizationBusinessSettingsTest.
class BusinessSettingsTest < ActiveSupport::TestCase
  test "no saved settings are the defaults" do
    assert_equal BusinessSettings::DEFAULTS, BusinessSettings.new(nil).effective
    assert_equal BusinessSettings::DEFAULTS, BusinessSettings.new({}).effective
  end

  test "saved settings replace the defaults, and the defaults are never changed" do
    effective = BusinessSettings.new("tax_rate" => 0.05).effective
    effective["order_notification_emails"] << "a@acme.test"

    assert_equal 0.05, effective["tax_rate"]
    assert_equal [], BusinessSettings::DEFAULTS["order_notification_emails"]
  end

  test "normalizing writes the review request switch as a real boolean and leaves the rest alone" do
    saved = { "review_requests_enabled" => "0", "tax_rate" => 0.05 }

    assert_equal({ "review_requests_enabled" => false, "tax_rate" => 0.05 }, BusinessSettings.normalize(saved))
    assert_equal "0", saved["review_requests_enabled"], "the settings given are not changed"
  end

  test "normalizing returns the settings it was given when there is no switch to write" do
    saved = { "tax_rate" => 0.05 }

    assert_same saved, BusinessSettings.normalize(saved)
    assert_nil BusinessSettings.normalize(nil)
    assert_equal [1], BusinessSettings.normalize([1])
  end

  test "review requests are on unless turned off" do
    assert BusinessSettings.new({}).review_requests_enabled?
    assert BusinessSettings.new("review_requests_enabled" => true).review_requests_enabled?
    assert_not BusinessSettings.new("review_requests_enabled" => false).review_requests_enabled?
  end
end
