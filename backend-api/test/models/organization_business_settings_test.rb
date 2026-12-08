# test/models/organization_business_settings_test.rb
# frozen_string_literal: true

require "test_helper"

# What a store's business settings (shipping, tax, invoice numbering, cash on delivery, returns,
# delivery estimates, staff emails) do through Organization: which values are refused and with
# which message, how the saved values combine with the defaults, and the review-request switch.
class OrganizationBusinessSettingsTest < ActiveSupport::TestCase
  setup do
    @org = Organization.create!(name: "Acme Retail", slug: "acme-#{SecureRandom.hex(4)}")
  end

  def settings_errors(settings)
    @org.business_settings = settings
    @org.valid?
    @org.errors[:business_settings]
  end

  # --- the effective settings ------------------------------------------------------------------

  test "a store with no saved settings gets the defaults" do
    assert_equal(
      {
        "shipping_flat_rate" => 50.0,
        "free_shipping_threshold" => 999.0,
        "remote_surcharge" => 100.0,
        "tax_rate" => 0.18,
        "prices_include_tax" => true,
        "gst_state" => nil,
        "shipping_tax_method" => "highest_rate",
        "invoice_prefix" => "INV",
        "credit_note_prefix" => "CN",
        "auto_refund_duplicate_payments" => false,
        "return_window_days" => 14,
        "cod_enabled" => false,
        "cod_max_order_value" => nil,
        "order_notification_emails" => [],
        "review_requests_enabled" => true,
      },
      @org.effective_business_settings
    )
  end

  test "saved settings replace the defaults one key at a time, and a nil never replaces a default" do
    @org.business_settings = { "tax_rate" => 0.05, "invoice_prefix" => nil, "unserviceable_pincodes" => ["5600"], "cod_enabled" => true }
    settings = @org.effective_business_settings

    assert_equal 0.05, settings["tax_rate"]
    assert_equal "INV", settings["invoice_prefix"]
    assert_equal true, settings["cod_enabled"]
    assert_equal ["5600"], settings["unserviceable_pincodes"], "settings the defaults don't know are kept"
  end

  test "changing the effective settings never changes the defaults" do
    settings = @org.effective_business_settings
    settings["order_notification_emails"] << "b@acme.test"
    settings["tax_rate"] = 0.05

    assert_equal 0.18, @org.effective_business_settings["tax_rate"]
    assert_equal [], Organization.new(name: "Other").effective_business_settings["order_notification_emails"]
  end

  test "settings that are not an object are ignored when reading" do
    @org.business_settings = [1]

    assert_equal 0.18, @org.effective_business_settings["tax_rate"]
  end

  # --- the review request switch ---------------------------------------------------------------

  test "review requests are on unless the store turns them off" do
    assert @org.review_requests_enabled?

    @org.business_settings = { "review_requests_enabled" => false }
    assert_not @org.review_requests_enabled?

    @org.business_settings = { "review_requests_enabled" => nil }
    assert @org.review_requests_enabled?
  end

  test "the review request setting is saved as a real boolean" do
    ["0", "off", "f", "false", false].each do |off|
      @org.business_settings = { "review_requests_enabled" => off, "tax_rate" => 0.18 }
      @org.valid?
      assert_equal false, @org.business_settings["review_requests_enabled"], "#{off.inspect} means off"
      assert_not @org.review_requests_enabled?
    end

    ["1", "on", "t", "true", true, "yes", "no", "anything"].each do |on|
      @org.business_settings = { "review_requests_enabled" => on }
      @org.valid?
      assert_equal true, @org.business_settings["review_requests_enabled"], "#{on.inspect} means on"
    end

    @org.business_settings = { "review_requests_enabled" => nil }
    @org.valid?
    assert_equal true, @org.business_settings["review_requests_enabled"], "nothing means on"
  end

  test "the review request setting is only written when the store has one" do
    @org.business_settings = { "tax_rate" => 0.18 }
    @org.valid?

    assert_equal({ "tax_rate" => 0.18 }, @org.business_settings)
  end

  # --- what is refused -------------------------------------------------------------------------

  test "empty or missing settings are valid" do
    assert_empty settings_errors({})
    assert_empty settings_errors(nil)
  end

  test "settings that are not an object are refused" do
    assert_equal ["must be a JSON object"], settings_errors([1])
    assert_equal ["must be a JSON object"], settings_errors("text")
  end

  test "shipping amounts are non-negative with at most two decimals" do
    assert_empty settings_errors("shipping_flat_rate" => "49.50", "free_shipping_threshold" => 1000)
    assert_equal ["shipping_flat_rate must be a non-negative amount with at most two decimals"], settings_errors("shipping_flat_rate" => -1)
    assert_equal ["shipping_flat_rate must be a non-negative amount with at most two decimals"], settings_errors("shipping_flat_rate" => "abc")
    assert_equal ["free_shipping_threshold must be a non-negative amount with at most two decimals"], settings_errors("free_shipping_threshold" => "9.999")
    assert_equal ["shipping_flat_rate must be a non-negative amount with at most two decimals"], settings_errors("shipping_flat_rate" => nil)
  end

  test "the tax rate is between 0 and 1 and one of the official GST rates" do
    assert_empty settings_errors("tax_rate" => 0.05)
    assert_empty settings_errors("tax_rate" => "0.18")
    assert_empty settings_errors("tax_rate" => 0)
    assert_equal ["tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)"], settings_errors("tax_rate" => 0.07)
    assert_equal ["tax_rate must be between 0.0 and 1.0",
                  "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)",],
                 settings_errors("tax_rate" => 2)
    assert_equal ["tax_rate must be between 0.0 and 1.0",
                  "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)",],
                 settings_errors("tax_rate" => -0.05)
    assert_equal ["tax_rate must be between 0.0 and 1.0",
                  "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)",],
                 settings_errors("tax_rate" => "abc")
    assert_equal ["tax_rate must be between 0.0 and 1.0"], settings_errors("tax_rate" => nil)
  end

  test "the shipping tax method must be a known method" do
    assert_empty settings_errors("shipping_tax_method" => "highest_rate")
    assert_equal ["shipping_tax_method must be one of #{GstCalculator::SHIPPING_TAX_METHODS.join(', ')}"], settings_errors("shipping_tax_method" => "free")
  end

  test "the GST state must be a real Indian state and agree with the GSTIN" do
    assert_empty settings_errors("gst_state" => "Karnataka")
    assert_empty settings_errors("gst_state" => "KA"), "a state code is accepted"
    assert_empty settings_errors("gst_state" => "")
    assert_equal ["gst_state must be a valid Indian state or union territory"], settings_errors("gst_state" => "Atlantis")

    @org.storefront_config = { "legal" => { "gstin" => "27AAPFU0955K1ZV" } }
    assert_empty settings_errors("gst_state" => "Maharashtra")
    assert_equal ["gst_state (Karnataka) does not match the state of the GSTIN (Maharashtra)"], settings_errors("gst_state" => "Karnataka")
  end

  test "invoice and credit note prefixes are 1 to 4 letters or digits and differ from each other" do
    assert_empty settings_errors("invoice_prefix" => "AB12", "credit_note_prefix" => "z")
    assert_equal ["invoice_prefix must be 1 to 4 letters or digits"], settings_errors("invoice_prefix" => "TOOLONG")
    assert_equal ["credit_note_prefix must be 1 to 4 letters or digits"], settings_errors("credit_note_prefix" => "A/B")
    assert_equal ["invoice_prefix must be 1 to 4 letters or digits", "credit_note_prefix must be 1 to 4 letters or digits"],
                 settings_errors("invoice_prefix" => "TOOLONG", "credit_note_prefix" => "A/B")
    assert_equal ["credit_note_prefix must differ from invoice_prefix"], settings_errors("invoice_prefix" => "ab", "credit_note_prefix" => "AB")
    assert_equal ["credit_note_prefix must differ from invoice_prefix"], settings_errors("invoice_prefix" => "CN")
  end

  test "once documents are numbered in a financial year, their prefix can only change from the next one" do
    travel_to Time.zone.local(2026, 12, 8, 12) do
      year = InvoiceSequence.fiscal_year_for(Time.current)
      assert_equal "2026-27", year
      @org.update!(business_settings: { "invoice_prefix" => "INV" })

      assert_empty settings_errors({ "invoice_prefix" => "TAX" }), "nothing numbered yet"

      InvoiceSequence.create!(org_id: @org.id, document_type: "invoice", fiscal_year: year, last_number: 3)
      @org.reload

      assert_equal ["invoice_prefix can't change during financial year 2026-27 because documents have already been issued in this series; " \
                    "it can be changed from 1 April"],
                   settings_errors({ "invoice_prefix" => "TAX" })
      assert_empty settings_errors({ "invoice_prefix" => "inv" }), "the same prefix in other letters is not a change"
      assert_empty settings_errors({ "invoice_prefix" => "INV", "credit_note_prefix" => "CRN" }), "the credit note series has no documents yet"

      InvoiceSequence.create!(org_id: @org.id, document_type: "credit_note", fiscal_year: year, last_number: 1)
      @org.reload
      assert_equal ["credit_note_prefix can't change during financial year 2026-27 because documents have already been issued in this series; " \
                    "it can be changed from 1 April"],
                   settings_errors({ "invoice_prefix" => "INV", "credit_note_prefix" => "CRN" })
    end
  end

  test "an empty series or an earlier financial year does not hold a prefix" do
    travel_to Time.zone.local(2026, 12, 8, 12) do
      InvoiceSequence.create!(org_id: @org.id, document_type: "invoice", fiscal_year: "2025-26", last_number: 40)
      InvoiceSequence.create!(org_id: @org.id, document_type: "credit_note", fiscal_year: "2026-27", last_number: 0)

      assert_empty settings_errors({ "invoice_prefix" => "TAX", "credit_note_prefix" => "CRN" })
    end
  end

  test "the cash on delivery limit is a positive amount, or blank for no limit" do
    assert_empty settings_errors("cod_max_order_value" => "5000")
    assert_empty settings_errors("cod_max_order_value" => "")
    assert_empty settings_errors("cod_max_order_value" => nil)
    message = "cod_max_order_value must be a positive amount with at most two decimals, or blank for no limit"
    assert_equal [message], settings_errors("cod_max_order_value" => "0")
    assert_equal [message], settings_errors("cod_max_order_value" => "-5")
    assert_equal [message], settings_errors("cod_max_order_value" => "abc")
    assert_equal [message], settings_errors("cod_max_order_value" => "10.123")
  end

  test "the return window is a whole number of days from 0 to 90" do
    assert_empty settings_errors("return_window_days" => 0)
    assert_empty settings_errors("return_window_days" => "90")
    message = "return_window_days must be a whole number between 0 and 90"
    [91, -1, "abc", "14.5", nil, ""].each { |bad| assert_equal [message], settings_errors("return_window_days" => bad), bad.inspect }
  end

  test "delivery time estimates are short text" do
    assert_empty settings_errors("standard_delivery_days" => "3-5 business days", "remote_delivery_days" => "")
    assert_equal ["standard_delivery_days must be short text such as \"3-5 business days\" (at most 40 characters)"],
                 settings_errors("standard_delivery_days" => 5)
    assert_equal ["remote_delivery_days must be short text such as \"3-5 business days\" (at most 40 characters)"],
                 settings_errors("remote_delivery_days" => "x" * 41)
    assert_empty settings_errors("remote_delivery_days" => "x" * 40)
  end

  test "unserviceable PIN codes are a list of up to 500 entries of 3 to 6 digits" do
    assert_empty settings_errors("unserviceable_pincodes" => ["560001", " 7440 ", "123"])
    assert_equal ["unserviceable_pincodes must be a list of PIN codes"], settings_errors("unserviceable_pincodes" => "560001")
    assert_equal ["unserviceable_pincodes can have at most 500 entries"], settings_errors("unserviceable_pincodes" => Array.new(501) { "560001" })
    assert_empty settings_errors("unserviceable_pincodes" => Array.new(500) { "560001" })
    assert_equal ["unserviceable_pincodes has invalid entries (use 3 to 6 digits, not starting with 0): abc, 12, 0123, 1234567, 5"],
                 settings_errors("unserviceable_pincodes" => ["abc", "12", "0123", "1234567", 5, 1]),
                 "only the first five bad entries are listed"
  end

  test "staff notification emails are a list of up to 5 valid addresses" do
    assert_empty settings_errors("order_notification_emails" => ["a@acme.test", " b@acme.test "])
    assert_equal ["order_notification_emails must be a list of email addresses"], settings_errors("order_notification_emails" => "a@acme.test")
    assert_equal ["order_notification_emails can have at most 5 addresses"], settings_errors("order_notification_emails" => Array.new(6) { |i| "a#{i}@acme.test" })
    assert_equal ["order_notification_emails has invalid addresses: nope, 7"], settings_errors("order_notification_emails" => ["a@acme.test", "nope", 7])
  end

  test "every problem is reported, setting by setting in a fixed order" do
    errors = settings_errors(
      "shipping_flat_rate" => -1,
      "free_shipping_threshold" => "x",
      "tax_rate" => 2,
      "shipping_tax_method" => "free",
      "gst_state" => "Atlantis",
      "invoice_prefix" => "TOOLONG",
      "cod_max_order_value" => "0",
      "return_window_days" => 99,
      "standard_delivery_days" => 5,
      "unserviceable_pincodes" => "x",
      "order_notification_emails" => "x"
    )

    assert_equal [
      "shipping_flat_rate must be a non-negative amount with at most two decimals",
      "free_shipping_threshold must be a non-negative amount with at most two decimals",
      "tax_rate must be between 0.0 and 1.0",
      "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)",
      "shipping_tax_method must be one of #{GstCalculator::SHIPPING_TAX_METHODS.join(', ')}",
      "gst_state must be a valid Indian state or union territory",
      "invoice_prefix must be 1 to 4 letters or digits",
      "cod_max_order_value must be a positive amount with at most two decimals, or blank for no limit",
      "return_window_days must be a whole number between 0 and 90",
      "standard_delivery_days must be short text such as \"3-5 business days\" (at most 40 characters)",
      "unserviceable_pincodes must be a list of PIN codes",
      "order_notification_emails must be a list of email addresses",
    ], errors
  end
end
