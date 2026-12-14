# test/integration/storefront_config_payloads_test.rb
# frozen_string_literal: true

require "test_helper"

# The store configuration as clients receive it: the public storefront payload, the "coming soon"
# payload of a draft store, the owner's settings payload, and the seller printed on invoices.
# Pinned in full so a change in how the payloads are built can't change what clients see.
class StorefrontConfigPayloadsTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @store.update!(
      name: "Acme Retail",
      status: "published",
      storefront_config: {
        "tagline" => "Clothes",
        "description" => "Shop",
        "store_name" => "Acme",
        "contact" => { "email" => "care@acme.test", "phone" => "1800", "address" => "1 Main Road" },
        "social_links" => { "facebook" => "https://facebook.com/acme" },
        "legal" => { "legal_entity_name" => "Acme LLP", "gstin" => "27AAPFU0955K1ZV", "grievance_officer" => { "name" => "Jane" } },
      },
      business_settings: {
        "gst_state" => "Maharashtra", "free_shipping_threshold" => "1500", "shipping_flat_rate" => "60", "tax_rate" => "0.05",
        "prices_include_tax" => false, "return_window_days" => "10", "cod_enabled" => true, "cod_max_order_value" => "5000.50",
      }
    )
    @owner_headers = auth_headers_for(users(:admin))
  end

  test "the public storefront payload" do
    get api_v1_storefront_config_url, as: :json

    assert_response :success
    assert_equal({ "id" => @store.id, "name" => "Acme Retail", "slug" => "carty", "status" => "published" }, response.parsed_body.dig("data", "organization"))
    assert_equal(
      {
        "store_name" => "Acme",
        "slug" => "carty",
        "site_url" => Rails.configuration.client_url.to_s.chomp("/"),
        "status" => "published",
        "ai_enabled" => Ai.enabled?,
        "tagline" => "Clothes",
        "description" => "Shop",
        "logo_url" => "/logo.svg",
        "logo" => nil,
        "favicon_url" => "/favicon.ico",
        "apple_touch_icon_url" => nil,
        "theme" => "modern",
        "colors" => { "primary" => "#7c3aed", "accent" => "#ec4899", "secondary" => "#14b8a6", "neutral" => "#171717" },
        "typography" => { "font_family" => "Inter", "heading_font" => "Outfit" },
        "layout" => { "banner_style" => "standard", "product_grid_columns" => 4 },
        "wording" => StorefrontConfig::DEFAULTS["wording"],
        "contact" => { "email" => "care@acme.test", "phone" => "1800", "address" => "1 Main Road" },
        "social_links" => { "facebook" => "https://facebook.com/acme", "twitter" => nil, "instagram" => nil, "linkedin" => nil },
        "navigation" => [{ "label" => "Home", "path" => "/" }, { "label" => "Products", "path" => "/products" }],
        "legal" => {
          "legal_entity_name" => "Acme LLP",
          "entity_structure" => "sole_proprietorship",
          "registration_number" => nil,
          "gstin" => "27AAPFU0955K1ZV",
          "gst_exempt" => false,
          "registered_address" => "1 Main Road",
          "customer_support_email" => "care@acme.test",
          "customer_support_phone" => "1800",
          "grievance_officer" => { "name" => "Jane", "designation" => "Grievance Officer", "email" => "care@acme.test", "phone" => "1800", "address" => "1 Main Road" },
        },
        "legal_disclosures_configured" => true,
        "missing_legal_disclosures" => [],
        "pages" => { "about" => false, "faq" => false },
        "announcement" => nil,
        "policies" => {
          "free_shipping_threshold" => "1500.0",
          "shipping_flat_rate" => "60.0",
          "remote_surcharge" => "100.0",
          "standard_delivery_days" => "3-5 business days",
          "remote_delivery_days" => "5-8 business days",
          "tax_rate" => "0.05",
          "prices_include_tax" => false,
          "return_window_days" => 10,
          "cash_on_delivery" => true,
          "cod_max_order_value" => "5000.5",
        },
      },
      response.parsed_body.dig("data", "storefront_config")
    )
  end

  test "policies fall back to the defaults, treat unreadable amounts as zero, and show no COD limit when none is set" do
    @store.update_columns(business_settings: { "free_shipping_threshold" => "lots", "tax_rate" => nil, "cod_max_order_value" => "", "prices_include_tax" => nil })

    get api_v1_storefront_config_url, as: :json

    assert_equal(
      { "free_shipping_threshold" => nil, "shipping_flat_rate" => "50.0", "remote_surcharge" => "100.0",
        "standard_delivery_days" => "3-5 business days", "remote_delivery_days" => "5-8 business days",
        "tax_rate" => "0.18", "prices_include_tax" => true, "return_window_days" => 14, "cash_on_delivery" => false,
        "cod_max_order_value" => nil, },
      response.parsed_body.dig("data", "storefront_config", "policies")
    )
  end

  test "free shipping turned off (a threshold of 0) is sent as no threshold, as checkout charges it" do
    @store.update!(business_settings: @store.business_settings.merge("free_shipping_threshold" => 0))

    get api_v1_storefront_config_url, as: :json

    assert_nil response.parsed_body.dig("data", "storefront_config", "policies", "free_shipping_threshold")
  end

  test "the public payload lists what is still missing before the store can be published" do
    @store.update!(storefront_config: { "legal" => { "entity_structure" => "private_limited_company" } })

    get api_v1_storefront_config_url, as: :json

    config = response.parsed_body.dig("data", "storefront_config")
    assert_equal false, config["legal_disclosures_configured"]
    assert_equal %w[registered_address customer_support_contact grievance_officer_name grievance_officer_email cin], config["missing_legal_disclosures"]
  end

  test "a draft store shows the public only its name, look and address" do
    @store.update!(status: "draft")

    get api_v1_storefront_config_url, as: :json

    assert_response :forbidden
    body = response.parsed_body
    assert_equal "Store is currently in draft mode and not open to the public", body["error"]
    assert_equal({ "id" => @store.id, "name" => "Acme Retail", "slug" => "carty", "status" => "draft" }, body.dig("data", "organization"))
    assert_equal(
      {
        "store_name" => "Acme",
        "site_url" => Rails.configuration.client_url.to_s.chomp("/"),
        "status" => "draft",
        "tagline" => "Clothes",
        "logo_url" => "/logo.svg",
        "logo" => nil,
        "favicon_url" => "/favicon.ico",
        "apple_touch_icon_url" => nil,
        "theme" => "modern",
        "colors" => { "primary" => "#7c3aed", "accent" => "#ec4899", "secondary" => "#14b8a6", "neutral" => "#171717" },
        "typography" => { "font_family" => "Inter", "heading_font" => "Outfit" },
      },
      body.dig("data", "storefront_config")
    )
  end

  test "the owner's settings payload is the saved configuration over the defaults" do
    get api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json

    assert_response :success
    data = response.parsed_body["data"]
    config = data["storefront_config"]
    assert_equal "Acme", config["store_name"]
    assert_equal "Acme LLP", config.dig("legal", "legal_entity_name")
    assert_equal "care@acme.test", config.dig("legal", "customer_support_email")
    assert_equal "1 Main Road", config.dig("contact", "address")
    assert_equal "modern", config["theme"]
    assert_match(/\A© \d{4} Acme Retail\. All rights reserved\.\z/, config.dig("footer", "copyright_text"))
    assert_equal(
      { "shipping_flat_rate" => "60", "free_shipping_threshold" => "1500", "remote_surcharge" => 100.0, "tax_rate" => "0.05", "prices_include_tax" => false,
        "gst_state" => "Maharashtra", "shipping_tax_method" => "highest_rate", "invoice_prefix" => "INV", "credit_note_prefix" => "CN",
        "auto_refund_duplicate_payments" => false, "return_window_days" => "10", "cod_enabled" => true, "cod_max_order_value" => "5000.50",
        "order_notification_emails" => [], "review_requests_enabled" => true, },
      data["business_settings"]
    )
  end

  test "saving settings returns the merged result and cleans what was sent" do
    patch api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json,
                                              params: { storefront_config: { tagline: " <b>New</b> tagline ", legal: { gstin: "27aapfu0955k1zv" } },
                                                        business_settings: { review_requests_enabled: "0", return_window_days: 7 }, }

    assert_response :success
    data = response.parsed_body["data"]
    assert_equal "New tagline", data.dig("storefront_config", "tagline")
    assert_equal "27AAPFU0955K1ZV", data.dig("storefront_config", "legal", "gstin")
    assert_equal "Acme LLP", data.dig("storefront_config", "legal", "legal_entity_name"), "what was not sent is kept"
    assert_equal false, data.dig("business_settings", "review_requests_enabled")
    assert_equal 7, data.dig("business_settings", "return_window_days")
    assert_equal "60", data.dig("business_settings", "shipping_flat_rate")
  end

  test "settings that break a rule are refused with the rule's message" do
    patch api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json,
                                              params: { storefront_config: { legal: { gstin: "123" } }, business_settings: { tax_rate: "0.07" } }

    assert_response :unprocessable_content
    assert_equal "Storefront config legal.gstin must be a valid 15-character GSTIN (e.g. 27AAPFU0955K1ZV), " \
                 "Business settings tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40), " \
                 "Business settings gst_state (Maharashtra) does not match the state of the GSTIN (Arunachal Pradesh)",
                 response.parsed_body["error"]
  end

  test "a contact email that is a number is refused, and the saved settings stay readable" do
    patch api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json,
                                              params: { storefront_config: { contact: { email: 12_345 } } }

    assert_response :unprocessable_content
    assert_equal "Storefront config contact.email must be a valid email address", response.parsed_body["error"]
    assert_equal "care@acme.test", @store.reload.support_email
  end

  test "publishing is refused while legal disclosures are missing" do
    @store.update!(status: "draft", storefront_config: {})

    post api_v1_admin_storefront_publish_url, headers: @owner_headers, as: :json

    assert_response :unprocessable_content
    assert_equal "Merchant legal disclosures required before publishing storefront. Missing: " \
                 "registered_address, customer_support_contact, grievance_officer_name, grievance_officer_email",
                 response.parsed_body["error"]
  end

  # --- the seller on a tax invoice -------------------------------------------------------------

  test "an invoice's seller is the store's legal details, GST registration and support contact" do
    seller = Order.new(organization: @store).invoice_seller_details

    assert_equal(
      { "legal_name" => "Acme LLP", "store_name" => "Acme", "address" => "1 Main Road", "gstin" => "27AAPFU0955K1ZV", "state" => "Maharashtra",
        "state_code" => "27", "gst_exempt" => false, "email" => "care@acme.test", "phone" => "1800", },
      seller
    )
  end

  test "the seller falls back to the store's name and leaves out what is not set" do
    @store.update_columns(storefront_config: {}, business_settings: {})

    assert_equal(
      { "legal_name" => "Acme Retail", "store_name" => "Acme Retail", "address" => nil, "gstin" => nil, "state" => nil,
        "state_code" => nil, "gst_exempt" => false, "email" => nil, "phone" => nil, },
      Order.new(organization: @store).invoice_seller_details
    )
  end

  test "the example GSTIN is left off the invoice where it isn't allowed, and the state comes from a real GSTIN" do
    @store.update_columns(business_settings: {}, storefront_config: { "legal" => { "gstin" => GstCalculator::DEMO_GSTINS.first, "gst_exempt" => true } })

    seller = Order.new(organization: @store).invoice_seller_details
    assert_equal GstCalculator::DEMO_GSTINS.first, seller["gstin"]
    assert_equal true, seller["gst_exempt"]

    GstCalculator.stub(:demo_gstin_allowed?, false) do
      seller = Order.new(organization: @store).invoice_seller_details
      assert_nil seller["gstin"]
      assert_nil seller["state"]
    end

    @store.update_columns(storefront_config: { "legal" => { "gstin" => "29ABCDE1234F1Z5" } })
    assert_equal({ "state" => "Karnataka", "state_code" => "29" }, Order.new(organization: @store).invoice_seller_details.slice("state", "state_code"))
  end

  test "an invoice keeps the seller it was issued with" do
    order = Order.new(organization: @store, invoice_seller: { "legal_name" => "Old Name Pvt Ltd" })

    assert_equal({ "legal_name" => "Old Name Pvt Ltd" }, order.invoice_seller_details)
  end
end
