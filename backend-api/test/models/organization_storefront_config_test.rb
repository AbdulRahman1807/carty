# test/models/organization_storefront_config_test.rb
# frozen_string_literal: true

require "test_helper"

# What a store's storefront configuration does through Organization: how it is cleaned before it
# is saved, which values are refused (and with which message), how the saved values and the
# defaults combine, and the facts read from it (support email, missing legal disclosures).
class OrganizationStorefrontConfigTest < ActiveSupport::TestCase
  setup do
    @org = Organization.new(name: "Acme Retail", slug: "acme-#{SecureRandom.hex(4)}")
  end

  def config_errors(config)
    @org.storefront_config = config
    @org.valid?
    @org.errors[:storefront_config]
  end

  def sanitized(config)
    @org.storefront_config = config
    @org.valid?
    @org.storefront_config
  end

  # --- the effective configuration -------------------------------------------------------------

  test "a store with no saved configuration gets the defaults, named after the store" do
    travel_to Time.zone.local(2027, 1, 15) do
      assert_equal(
        {
          "store_name" => "Acme Retail",
          "tagline" => "",
          "description" => "",
          "logo_url" => "/logo.svg",
          "favicon_url" => "/favicon.ico",
          "theme" => "modern",
          "colors" => { "primary" => "#7c3aed", "accent" => "#ec4899", "secondary" => "#14b8a6", "neutral" => "#171717" },
          "typography" => { "font_family" => "Inter", "heading_font" => "Outfit" },
          "layout" => { "banner_style" => "standard", "product_grid_columns" => 4 },
          "wording" => {
            "return_reasons" => ["Damaged or defective", "Wrong item received", "Not what I expected", "Not as described", "Changed my mind", "Other"],
            "review_prompt" => "How is the quality and value?",
            "chat_placeholder" => "Ask about products, prices, delivery...",
          },
          "contact" => { "email" => nil, "phone" => nil, "address" => nil },
          "legal" => {
            "legal_entity_name" => "Acme Retail",
            "entity_structure" => "sole_proprietorship",
            "registration_number" => nil,
            "gstin" => nil,
            "gst_exempt" => false,
            "registered_address" => nil,
            "customer_support_email" => nil,
            "customer_support_phone" => nil,
            "grievance_officer" => { "name" => nil, "designation" => "Grievance Officer", "email" => nil, "phone" => nil, "address" => nil },
          },
          "social_links" => { "facebook" => nil, "twitter" => nil, "instagram" => nil, "linkedin" => nil },
          "navigation" => [{ "label" => "Home", "path" => "/" }, { "label" => "Products", "path" => "/products" }],
          "footer" => {
            "about_text" => nil,
            "copyright_text" => "© 2027 Acme Retail. All rights reserved.",
            "quick_links" => [
              { "label" => "Home", "path" => "/" },
              { "label" => "Products", "path" => "/products" },
              { "label" => "Shopping Cart", "path" => "/cart" },
            ],
            "customer_service_links" => [
              { "label" => "Contact Us", "path" => "/contact" },
              { "label" => "Shipping Info", "path" => "/shipping-policy" },
              { "label" => "Returns", "path" => "/refund-policy" },
            ],
          },
        },
        @org.effective_storefront_config
      )
    end
  end

  test "saved values replace the defaults one key at a time, and a nil never replaces a default" do
    @org.storefront_config = {
      "tagline" => nil,
      "description" => "",
      "colors" => { "primary" => "#111111", "accent" => nil },
      "custom_key" => "kept",
    }
    config = @org.effective_storefront_config

    assert_equal "", config["tagline"], "nil keeps the default"
    assert_equal "", config["description"], "an empty string is a value"
    assert_equal({ "primary" => "#111111", "accent" => "#ec4899", "secondary" => "#14b8a6", "neutral" => "#171717" }, config["colors"])
    assert_equal "kept", config["custom_key"], "keys the defaults don't know are kept"
  end

  # --- text is kept as typed -------------------------------------------------------------------

  test "text keeps what was typed: ampersands, apostrophes, quotes and comparisons are not turned into entities" do
    typed = {
      "store_name" => "Smith & Sons", "tagline" => "Men's tools, \"made\" to last", "description" => "Blades 5 < 6 mm, from ₹99 > ₹0",
      "contact" => { "address" => "Unit 2 & 3, King's Road" },
      "legal" => { "legal_entity_name" => "Smith & Sons LLP", "grievance_officer" => { "name" => "D'Souza" } },
    }

    assert_equal typed, sanitized(typed.deep_dup)
    assert_equal "Smith & Sons LLP", InvoiceSeller.details_for(@org)["legal_name"], "as a tax invoice prints it"
  end

  test "a non-breaking space, as pasted from a document, stays a space" do
    assert_equal "10\u00a0mm blades", sanitized("tagline" => "10\u00a0mm blades")["tagline"]
  end

  test "markup is removed even when typed as entities, and cleaning again changes nothing" do
    config = sanitized("tagline" => "<b>Bold</b> & co", "description" => "&lt;img src=x onerror=alert(1)&gt;Hello", "store_name" => "A &amp;amp; B")

    assert_equal({ "tagline" => "Bold & co", "description" => "Hello", "store_name" => "A & B" }, config)
    assert_equal config, sanitized(config.deep_dup)
  end

  # --- the store's own wording -----------------------------------------------------------------

  test "wording is saved as plain text, without HTML and without escaping what was typed" do
    wording = sanitized("wording" => {
      "return_reasons" => ["  <b>Didn't</b> work  ", "Size & finish"],
      "review_prompt" => " <i>How's</i> it, 5 < 6? ",
      "chat_placeholder" => "Ask us \"anything\"",
    })["wording"]

    assert_equal ["Didn't work", "Size & finish"], wording["return_reasons"]
    assert_equal "How's it, 5 < 6?", wording["review_prompt"]
    assert_equal "Ask us \"anything\"", wording["chat_placeholder"]
    assert_empty @org.errors[:storefront_config]
  end

  test "there must be one to ten return reasons, each given, short and listed once" do
    size_message = "wording.return_reasons must be 1 to 10 reasons of up to 60 characters each"
    reasons = ->(list) { config_errors("wording" => { "return_reasons" => list }) }

    assert_empty reasons.call((1..10).map { |n| "Reason #{n}" })
    assert_empty reasons.call(["a" * 60])
    [[], (1..11).map { |n| "Reason #{n}" }, ["a" * 61], ["Other", " "], ["Other", 5], "Other"].each do |list|
      assert_equal [size_message], reasons.call(list), list.inspect
    end
    assert_equal ["wording.return_reasons must not repeat a reason"], reasons.call(["Other", "other"])
  end

  test "the review prompt and chat placeholder are short text" do
    assert_empty config_errors("wording" => { "review_prompt" => "a" * 150, "chat_placeholder" => "a" * 80 })
    assert_equal ["wording.review_prompt must be 150 characters or fewer", "wording.chat_placeholder must be 80 characters or fewer"],
                 config_errors("wording" => { "review_prompt" => "a" * 151, "chat_placeholder" => "a" * 81 })
    assert_equal ["wording.review_prompt must be text"], config_errors("wording" => { "review_prompt" => 5 })
    assert_equal ["wording must be an object"], config_errors("wording" => "plain")
  end

  test "a saved list replaces the default list whole" do
    @org.storefront_config = { "navigation" => [{ "label" => "Shop", "path" => "/shop" }] }

    assert_equal [{ "label" => "Shop", "path" => "/shop" }], @org.effective_storefront_config["navigation"]
  end

  test "changing the effective configuration never changes the defaults" do
    config = @org.effective_storefront_config
    config["colors"]["primary"] = "#999999"
    config["navigation"] << { "label" => "Extra", "path" => "/extra" }
    config["footer"]["quick_links"].clear

    assert_equal "#7c3aed", @org.effective_storefront_config.dig("colors", "primary")
    assert_equal 2, @org.effective_storefront_config["navigation"].size
    assert_equal 3, Organization.new(name: "Other").effective_storefront_config.dig("footer", "quick_links").size
  end

  test "a saved store name changes the displayed name and the legal name, never the copyright line" do
    travel_to Time.zone.local(2027, 1, 15) do
      @org.storefront_config = { "store_name" => "Acme Boutique" }
      config = @org.effective_storefront_config

      assert_equal "Acme Boutique", config["store_name"]
      assert_equal "Acme Boutique", config.dig("legal", "legal_entity_name")
      assert_equal "© 2027 Acme Retail. All rights reserved.", config.dig("footer", "copyright_text")
    end
  end

  test "saved copyright text and legal name are kept" do
    @org.storefront_config = { "footer" => { "copyright_text" => "All mine" }, "legal" => { "legal_entity_name" => "Acme LLP" } }
    config = @org.effective_storefront_config

    assert_equal "All mine", config.dig("footer", "copyright_text")
    assert_equal "Acme LLP", config.dig("legal", "legal_entity_name")
  end

  test "contact details fill the blank legal customer-care details, and the officer takes the legal ones" do
    @org.storefront_config = { "contact" => { "email" => "hello@acme.test", "phone" => "+91 99999 00000", "address" => "1 Main Road" } }
    legal = @org.effective_storefront_config["legal"]

    assert_equal "1 Main Road", legal["registered_address"]
    assert_equal "hello@acme.test", legal["customer_support_email"]
    assert_equal "+91 99999 00000", legal["customer_support_phone"]
    assert_equal "hello@acme.test", legal.dig("grievance_officer", "email")
    assert_equal "1 Main Road", legal.dig("grievance_officer", "address")
    assert_equal "+91 99999 00000", legal.dig("grievance_officer", "phone")
  end

  test "legal customer-care details fill the blank public contact details" do
    @org.storefront_config = { "legal" => { "customer_support_email" => "care@acme.test", "customer_support_phone" => "1800", "registered_address" => "9 Hill Street" } }
    contact = @org.effective_storefront_config["contact"]

    assert_equal({ "email" => "care@acme.test", "phone" => "1800", "address" => "9 Hill Street" }, contact)
  end

  test "details that are filled in are never overwritten by the other section" do
    @org.storefront_config = {
      "contact" => { "email" => "public@acme.test", "phone" => "111", "address" => "Public Lane" },
      "legal" => {
        "customer_support_email" => "legal@acme.test",
        "customer_support_phone" => "222",
        "registered_address" => "Legal Lane",
        "grievance_officer" => { "email" => "officer@acme.test", "phone" => "333", "address" => "Officer Lane" },
      },
    }
    config = @org.effective_storefront_config

    assert_equal({ "email" => "public@acme.test", "phone" => "111", "address" => "Public Lane" }, config["contact"])
    assert_equal "legal@acme.test", config.dig("legal", "customer_support_email")
    assert_equal({ "name" => nil, "designation" => "Grievance Officer", "email" => "officer@acme.test", "phone" => "333", "address" => "Officer Lane" },
                 config.dig("legal", "grievance_officer"))
  end

  test "a legal section that is not an object is returned as saved, without the fallbacks" do
    @org.storefront_config = { "legal" => "n/a", "contact" => { "email" => "hello@acme.test" } }
    config = @org.effective_storefront_config

    assert_equal "n/a", config["legal"]
    assert_equal({ "email" => "hello@acme.test", "phone" => nil, "address" => nil }, config["contact"])
  end

  test "a configuration that is not an object is ignored when reading" do
    @org.storefront_config = [1, 2]

    assert_equal "modern", @org.effective_storefront_config["theme"]
  end

  # --- facts read from the configuration -------------------------------------------------------

  test "the support email is the legal customer-care email, else the public contact email" do
    assert_nil @org.support_email

    @org.storefront_config = { "contact" => { "email" => " public@acme.test " } }
    assert_equal "public@acme.test", @org.support_email

    @org.storefront_config = { "contact" => { "email" => "public@acme.test" }, "legal" => { "customer_support_email" => " legal@acme.test " } }
    assert_equal "legal@acme.test", @org.support_email
  end

  test "staff emails go to the listed addresses, tidied and without repeats, else the support email, else nobody" do
    assert_equal [], @org.order_notification_recipients

    @org.storefront_config = { "contact" => { "email" => "care@acme.test" } }
    assert_equal ["care@acme.test"], @org.order_notification_recipients

    @org.business_settings = { "order_notification_emails" => [" Ops@Acme.test ", "ops@acme.test", "", "owner@acme.test"] }
    assert_equal ["ops@acme.test", "owner@acme.test"], @org.order_notification_recipients

    @org.business_settings = { "order_notification_emails" => ["", "  "] }
    assert_equal ["care@acme.test"], @org.order_notification_recipients
  end

  test "legal disclosures: a bare store lacks the address, a contact, and the grievance officer" do
    assert_not @org.legal_disclosures_configured?
    assert_equal %w[registered_address customer_support_contact grievance_officer_name grievance_officer_email],
                 @org.missing_legal_disclosures
  end

  test "legal disclosures: one support contact or the address fills several gaps" do
    @org.storefront_config = { "contact" => { "email" => "care@acme.test", "address" => "1 Main Road" }, "legal" => { "grievance_officer" => { "name" => "Jane" } } }

    assert_equal [], @org.missing_legal_disclosures
    assert @org.legal_disclosures_configured?
  end

  test "legal disclosures: a support phone alone counts as a contact, but the officer then needs an email" do
    @org.storefront_config = { "contact" => { "phone" => "1800", "address" => "1 Main Road" }, "legal" => { "grievance_officer" => { "name" => "Jane" } } }

    assert_equal %w[grievance_officer_email], @org.missing_legal_disclosures
  end

  test "legal disclosures: a company needs its CIN and an LLP its LLPIN" do
    complete = { "contact" => { "email" => "care@acme.test", "address" => "1 Main Road" }, "legal" => { "grievance_officer" => { "name" => "Jane" } } }

    @org.storefront_config = complete.deep_merge("legal" => { "entity_structure" => "private_limited_company" })
    assert_equal %w[cin], @org.missing_legal_disclosures

    @org.storefront_config = complete.deep_merge("legal" => { "entity_structure" => "public_limited_company", "registration_number" => "U74999MH2023PTC123456" })
    assert_equal [], @org.missing_legal_disclosures

    @org.storefront_config = complete.deep_merge("legal" => { "entity_structure" => "limited_liability_partnership" })
    assert_equal %w[llpin], @org.missing_legal_disclosures

    @org.storefront_config = complete.deep_merge("legal" => { "entity_structure" => "partnership" })
    assert_equal [], @org.missing_legal_disclosures
  end

  # --- cleaning before saving ------------------------------------------------------------------

  test "text fields lose their HTML and surrounding spaces" do
    config = sanitized(
      "store_name" => "  <b>Acme</b> Retail ",
      "tagline" => "<i>Best</i> shop",
      "description" => " <script>x</script>Clothes ",
      "contact" => { "email" => " <b>care@acme.test</b> ", "phone" => " <i>123</i> ", "address" => " <u>1 Main</u> Road " },
      "legal" => {
        "legal_entity_name" => "<b>Acme</b> LLP ",
        "registered_address" => " <p>2 Side</p> Street",
        "customer_support_phone" => " <b>456</b> ",
        "grievance_officer" => { "name" => "<b>Jane</b> ", "designation" => " <i>Officer</i>", "phone" => " <b>789</b>", "address" => "<u>3 Back</u> Lane " },
      }
    )

    assert_equal "Acme Retail", config["store_name"]
    assert_equal "Best shop", config["tagline"]
    assert_equal "xClothes", config["description"]
    assert_equal({ "email" => "care@acme.test", "phone" => "123", "address" => "1 Main Road" }, config["contact"])
    assert_equal "Acme LLP", config.dig("legal", "legal_entity_name")
    assert_equal "2 Side Street", config.dig("legal", "registered_address")
    assert_equal "456", config.dig("legal", "customer_support_phone")
    assert_equal({ "name" => "Jane", "designation" => "Officer", "phone" => "789", "address" => "3 Back Lane" }, config.dig("legal", "grievance_officer"))
  end

  test "registration numbers and GSTINs are upper-cased, emails in the legal section lower-cased" do
    config = sanitized(
      "contact" => { "email" => " Care@Acme.TEST " },
      "legal" => {
        "registration_number" => " <b>u74999mh2023ptc123456</b> ",
        "gstin" => " 27aapfu0955k1zv ",
        "customer_support_email" => " <i>LEGAL@Acme.test</i> ",
        "grievance_officer" => { "email" => " Officer@ACME.test " },
      }
    )

    assert_equal "Care@Acme.TEST", config.dig("contact", "email"), "the public contact email keeps its case"
    assert_equal "U74999MH2023PTC123456", config.dig("legal", "registration_number")
    assert_equal "27AAPFU0955K1ZV", config.dig("legal", "gstin")
    assert_equal "legal@acme.test", config.dig("legal", "customer_support_email")
    assert_equal "officer@acme.test", config.dig("legal", "grievance_officer", "email")
  end

  test "colors are trimmed and lower-cased but not stripped of HTML, and other values are left alone" do
    config = sanitized(
      "colors" => { "primary" => " #ABCDEF ", "accent" => "<b>#FFF</b>", "secondary" => 12 },
      "typography" => { "font_family" => " Inter " },
      "theme" => " Modern ",
      "logo_url" => " /logo.svg ",
      "navigation" => [{ "label" => " <b>Home</b> ", "path" => "/" }],
      "store_name" => 5
    )

    assert_equal({ "primary" => "#abcdef", "accent" => "<b>#fff</b>", "secondary" => 12 }, config["colors"])
    assert_equal({ "font_family" => " Inter " }, config["typography"])
    assert_equal " Modern ", config["theme"]
    assert_equal " /logo.svg ", config["logo_url"]
    assert_equal [{ "label" => " <b>Home</b> ", "path" => "/" }], config["navigation"]
    assert_equal 5, config["store_name"]
  end

  test "sections that are not objects are left as saved" do
    config = sanitized("contact" => "x", "legal" => ["y"], "colors" => "z")

    assert_equal({ "contact" => "x", "legal" => ["y"], "colors" => "z" }, config)
  end

  test "a grievance officer that is not an object is left as saved" do
    config = sanitized("legal" => { "grievance_officer" => " <b>Jane</b> ", "gstin" => "27aapfu0955k1zv" })

    assert_equal " <b>Jane</b> ", config.dig("legal", "grievance_officer")
    assert_equal "27AAPFU0955K1ZV", config.dig("legal", "gstin")
  end

  # --- what is refused -------------------------------------------------------------------------

  test "an empty or missing configuration is valid" do
    assert_empty config_errors({})
    assert_empty config_errors(nil)
  end

  test "a configuration that is not an object is refused" do
    assert_equal ["must be a JSON object"], config_errors([1])
    assert_equal ["must be a JSON object"], config_errors("text")
  end

  test "the theme must be one of the known themes" do
    assert_empty config_errors("theme" => "classic")
    assert_equal ["theme must be one of: modern, classic, minimal, vibrant"], config_errors("theme" => "neon")
  end

  test "colors must be an object of hex codes" do
    assert_empty config_errors("colors" => { "primary" => "#fff", "accent" => "#A1B2C3", "secondary" => "", "neutral" => nil })
    assert_equal ["colors must be an object"], config_errors("colors" => "red")
    assert_equal ["colors.primary must be a valid hex color code (e.g. #7c3aed)",
                  "colors.neutral must be a valid hex color code (e.g. #7c3aed)",],
                 config_errors("colors" => { "primary" => "red", "accent" => "#abc", "neutral" => 123 })
    assert_empty config_errors("colors" => { "unknown" => "red" }), "only the four known colors are checked"
  end

  test "typography fonts must be from the allowed lists" do
    assert_empty config_errors("typography" => { "font_family" => "Poppins", "heading_font" => "Playfair Display" })
    assert_equal ["typography must be an object"], config_errors("typography" => ["Inter"])
    assert_equal ["typography.font_family must be one of: Inter, Outfit, Roboto, Poppins, Playfair Display",
                  "typography.heading_font must be one of: Outfit, Inter, Playfair Display, Poppins, Roboto",],
                 config_errors("typography" => { "font_family" => "Comic Sans", "heading_font" => "Papyrus" })
  end

  test "layout banner style and grid columns are checked, and a layout that is not an object is ignored" do
    assert_empty config_errors("layout" => { "banner_style" => "hero_split", "product_grid_columns" => "3" })
    assert_empty config_errors("layout" => "wide")
    assert_equal ["layout.banner_style must be one of: standard, hero_split, minimal",
                  "layout.product_grid_columns must be 3 or 4",],
                 config_errors("layout" => { "banner_style" => "full", "product_grid_columns" => 5 })
  end

  test "logo and favicon addresses must be http(s) addresses or paths" do
    assert_empty config_errors("logo_url" => "https://cdn.acme.test/logo.png", "favicon_url" => "/favicon.ico")
    assert_empty config_errors("logo_url" => "http://cdn.acme.test/logo.png")
    assert_equal ["logo_url must be a safe URL or asset path", "favicon_url must be a safe URL or asset path"],
                 config_errors("logo_url" => "javascript:alert(1)", "favicon_url" => "data:image/png;base64,AAAA")
    assert_equal ["logo_url must be a safe URL or asset path"], config_errors("logo_url" => "ftp://acme.test/logo.png")
    assert_equal ["favicon_url must be a safe URL or asset path"], config_errors("favicon_url" => 5)
    assert_equal ["logo_url must be a safe URL or asset path"], config_errors("logo_url" => "/with space.png")
  end

  test "social links must be web addresses, and links that are not an object are ignored" do
    assert_empty config_errors("social_links" => { "facebook" => "https://facebook.com/acme", "twitter" => "http://x.com/acme", "instagram" => "" })
    assert_empty config_errors("social_links" => "none")
    assert_equal ["social_links.facebook must be a valid https URL", "social_links.myspace must be a valid https URL"],
                 config_errors("social_links" => { "facebook" => "facebook.com/acme", "myspace" => "javascript:x" })
  end

  test "navigation entries need a label and a path starting with a slash, and a list that is not an array is ignored" do
    assert_empty config_errors("navigation" => [{ "label" => "Shop", "path" => "/shop" }])
    assert_empty config_errors("navigation" => "Shop")
    assert_equal ["navigation[1] must contain a label and a relative path starting with /",
                  "navigation[2] must contain a label and a relative path starting with /",
                  "navigation[3] must contain a label and a relative path starting with /",],
                 config_errors("navigation" => [{ "label" => "A", "path" => "/a" }, { "label" => "", "path" => "/b" }, { "label" => "C", "path" => "c" }, "x"])
  end

  test "the legal section must be an object with a known entity structure" do
    assert_equal ["legal must be an object"], config_errors("legal" => "n/a")
    assert_empty config_errors("legal" => { "entity_structure" => "other" })
    assert_equal ["legal.entity_structure must be one of: sole_proprietorship, partnership, limited_liability_partnership, " \
                  "private_limited_company, public_limited_company, other"],
                 config_errors("legal" => { "entity_structure" => "cooperative" })
  end

  test "a company registration number must be a CIN and an LLP's an LLPIN; other structures are not checked" do
    cin_message = "legal.registration_number (CIN) must be a valid 21-character Corporate Identification Number (e.g. U74999MH2023PTC123456)"
    llpin_message = "legal.registration_number (LLPIN) must be a valid LLP Identification Number (e.g. AAA-1234)"

    assert_empty config_errors("legal" => { "entity_structure" => "private_limited_company", "registration_number" => "u74999mh2023ptc123456" })
    assert_equal [cin_message], config_errors("legal" => { "entity_structure" => "public_limited_company", "registration_number" => "12345" })
    assert_empty config_errors("legal" => { "entity_structure" => "limited_liability_partnership", "registration_number" => "AAA-1234" })
    assert_empty config_errors("legal" => { "entity_structure" => "limited_liability_partnership", "registration_number" => "ABC1234" })
    assert_equal [llpin_message], config_errors("legal" => { "entity_structure" => "limited_liability_partnership", "registration_number" => "12" })
    assert_empty config_errors("legal" => { "entity_structure" => "partnership", "registration_number" => "anything" })
    assert_empty config_errors("legal" => { "entity_structure" => "private_limited_company", "registration_number" => "" })
  end

  test "a GSTIN must be 15 characters in the official layout, and the example GSTIN only counts where it is allowed" do
    demo = GstCalculator::DEMO_GSTINS.first

    assert_empty config_errors("legal" => { "gstin" => "27AAPFU0955K1ZV" })
    assert_empty config_errors("legal" => { "gstin" => "27aapfu0955k1zv" }), "lower case is upper-cased first"
    assert_equal ["legal.gstin must be a valid 15-character GSTIN (e.g. 27AAPFU0955K1ZV)"], config_errors("legal" => { "gstin" => "123" })

    assert_empty config_errors("legal" => { "gstin" => demo })
    GstCalculator.stub(:demo_gstin_allowed?, false) do
      assert_equal ["legal.gstin is the example GSTIN; enter the store's own GST registration number"], config_errors("legal" => { "gstin" => demo })
    end
  end

  test "legal and grievance officer emails must be valid addresses, and an officer must be an object" do
    assert_empty config_errors("legal" => { "customer_support_email" => "care@acme.test", "grievance_officer" => { "email" => "officer@acme.test" } })
    assert_equal ["legal.customer_support_email must be a valid email address"], config_errors("legal" => { "customer_support_email" => "care" })
    assert_equal ["legal.grievance_officer.email must be a valid email address"], config_errors("legal" => { "grievance_officer" => { "email" => "officer" } })
    assert_equal ["legal.grievance_officer must be an object"], config_errors("legal" => { "grievance_officer" => "Jane" })
  end

  test "the contact section must be an object, and its email a valid address" do
    assert_empty config_errors("contact" => { "email" => "care@acme.test", "phone" => "1800", "address" => "1 Main Road" })
    assert_empty config_errors("contact" => { "email" => "", "phone" => nil })
    assert_equal ["contact must be an object"], config_errors("contact" => "care@acme.test")
    assert_equal ["contact.email must be a valid email address"], config_errors("contact" => { "email" => "care" })
    assert_equal ["contact.email must be a valid email address"], config_errors("contact" => { "email" => 12_345 }),
                 "a number is not an address; it used to be saved and then break Organization#support_email"
  end

  test "text fields must hold text, not numbers or other values" do
    assert_equal ["store_name must be text", "tagline must be text", "description must be text"],
                 config_errors("store_name" => 1, "tagline" => true, "description" => ["x"])
    assert_equal ["contact.phone must be text", "contact.address must be text"],
                 config_errors("contact" => { "phone" => 1_800, "address" => { "line" => "1 Main Road" } })
    assert_equal ["legal.legal_entity_name must be text", "legal.registered_address must be text", "legal.customer_support_phone must be text"],
                 config_errors("legal" => { "legal_entity_name" => 7, "registered_address" => 8, "customer_support_phone" => 9 })
    assert_equal ["legal.grievance_officer.name must be text", "legal.grievance_officer.designation must be text",
                  "legal.grievance_officer.phone must be text", "legal.grievance_officer.address must be text",],
                 config_errors("legal" => { "grievance_officer" => { "name" => 1, "designation" => 2, "phone" => 3, "address" => 4 } })
    assert_empty config_errors("store_name" => nil, "tagline" => "", "contact" => { "phone" => nil })
  end

  test "a number where an email belongs is refused with the email message, once" do
    assert_equal ["legal.customer_support_email must be a valid email address"], config_errors("legal" => { "customer_support_email" => 5 })
    assert_equal ["legal.grievance_officer.email must be a valid email address"], config_errors("legal" => { "grievance_officer" => { "email" => 6 } })
  end

  test "every problem is reported, section by section in a fixed order" do
    errors = config_errors(
      "theme" => "neon",
      "colors" => { "primary" => "red" },
      "typography" => { "font_family" => "Papyrus" },
      "layout" => { "banner_style" => "full" },
      "logo_url" => "javascript:x",
      "social_links" => { "facebook" => "no" },
      "navigation" => [{ "label" => "", "path" => "/" }],
      "legal" => { "entity_structure" => "cooperative", "gstin" => "1", "customer_support_email" => "x", "grievance_officer" => { "email" => "y" } }
    )

    assert_equal [
      "theme must be one of: modern, classic, minimal, vibrant",
      "colors.primary must be a valid hex color code (e.g. #7c3aed)",
      "typography.font_family must be one of: Inter, Outfit, Roboto, Poppins, Playfair Display",
      "layout.banner_style must be one of: standard, hero_split, minimal",
      "logo_url must be a safe URL or asset path",
      "social_links.facebook must be a valid https URL",
      "navigation[0] must contain a label and a relative path starting with /",
      "legal.entity_structure must be one of: sole_proprietorship, partnership, limited_liability_partnership, " \
      "private_limited_company, public_limited_company, other",
      "legal.gstin must be a valid 15-character GSTIN (e.g. 27AAPFU0955K1ZV)",
      "legal.customer_support_email must be a valid email address",
      "legal.grievance_officer.email must be a valid email address",
    ], errors
  end

  test "messages from every part of the store are listed in the order the rules run" do
    @org.name = "A"
    @org.slug = "api"
    @org.storefront_config = { "theme" => "neon" }
    @org.business_settings = { "tax_rate" => "2" }

    assert_not @org.valid?
    assert_equal [
      "Name is too short (minimum is 2 characters)",
      "Slug is reserved and cannot be used as a store slug",
      "Storefront config theme must be one of: modern, classic, minimal, vibrant",
      "Business settings tax_rate must be between 0.0 and 1.0",
      "Business settings tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)",
    ], @org.errors.full_messages
  end
end
