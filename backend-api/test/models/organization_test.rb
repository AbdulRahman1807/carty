# test/models/organization_test.rb
# frozen_string_literal: true

require "test_helper"

class OrganizationTest < ActiveSupport::TestCase
  setup do
    @org = Organization.create!(
      name: "Acme Retail",
      slug: "acme-retail-#{SecureRandom.hex(4)}",
      status: "draft",
      is_active: true
    )
  end

  test "default storefront config includes legal section structure" do
    config = @org.effective_storefront_config
    assert config.key?("legal")
    assert_equal "sole_proprietorship", config["legal"]["entity_structure"]
    assert_equal false, config["legal"]["gst_exempt"]
    assert config["legal"].key?("grievance_officer")
  end

  test "effective_storefront_config falls back to org name and contact info when legal fields blank" do
    @org.update!(
      storefront_config: {
        "contact" => {
          "email" => "contact@acme.test",
          "address" => "123 Market St, Mumbai, India",
          "phone" => "+91 98765 00000",
        },
      }
    )

    effective = @org.effective_storefront_config
    assert_equal "Acme Retail", effective["legal"]["legal_entity_name"]
    assert_equal "123 Market St, Mumbai, India", effective["legal"]["registered_address"]
    assert_equal "contact@acme.test", effective["legal"]["customer_support_email"]
  end

  test "public contact details fall back to the legal customer-care details, and the support email is shared" do
    @org.update!(storefront_config: {
      "legal" => { "customer_support_email" => "care@acme.test", "customer_support_phone" => "+91 90000 00000",
                   "registered_address" => "1 Legal Lane, Pune", },
    })
    effective = @org.effective_storefront_config
    assert_equal "care@acme.test", effective.dig("contact", "email"), "footer and Contact Us read contact.email"
    assert_equal "+91 90000 00000", effective.dig("contact", "phone")
    assert_equal "1 Legal Lane, Pune", effective.dig("contact", "address")
    assert_equal "care@acme.test", PublicStorefrontConfig.new(@org).as_json[:contact]["email"]
    assert_equal "care@acme.test", @org.support_email

    @org.update!(storefront_config: { "contact" => { "email" => "hello@acme.test" }, "legal" => { "customer_support_email" => "care@acme.test" } })
    assert_equal "hello@acme.test", @org.effective_storefront_config.dig("contact", "email"), "an explicit contact email is kept"
  end

  test "legal_disclosures_configured? returns false when required statutory fields are missing" do
    assert_not @org.legal_disclosures_configured?
    missing = @org.missing_legal_disclosures
    assert_includes missing, "registered_address"
    assert_includes missing, "grievance_officer_name"
    assert_includes missing, "grievance_officer_email"

    # When org name is also empty, legal_entity_name is missing
    @org.name = ""
    assert_includes @org.missing_legal_disclosures, "legal_entity_name"
  end

  test "legal_disclosures_configured? returns true when all required statutory fields are present" do
    @org.update!(
      storefront_config: {
        "legal" => {
          "legal_entity_name" => "Acme Retail Private Limited",
          "entity_structure" => "private_limited_company",
          "registration_number" => "U74999MH2023PTC123456",
          "gstin" => "27AAPFU0955K1ZV",
          "registered_address" => "456 Corporate Ave, Mumbai 400001, Maharashtra, India",
          "customer_support_email" => "care@acmeretail.test",
          "customer_support_phone" => "+91 98765 43210",
          "grievance_officer" => {
            "name" => "Rajesh Kumar",
            "designation" => "Nodal Grievance Redressal Officer",
            "email" => "grievance@acmeretail.test",
            "phone" => "+91 98765 43210",
            "address" => "456 Corporate Ave, Mumbai 400001, Maharashtra, India",
          },
        },
      }
    )

    assert @org.legal_disclosures_configured?
    assert_empty @org.missing_legal_disclosures
  end

  test "validates entity structure from allowed whitelist" do
    @org.storefront_config = {
      "legal" => { "entity_structure" => "invalid_structure" },
    }
    assert_not @org.valid?
    assert_match(/must be one of: sole_proprietorship, partnership, limited_liability_partnership/i, @org.errors[:storefront_config].join(", "))

    @org.storefront_config = {
      "legal" => { "entity_structure" => "limited_liability_partnership" },
    }
    assert @org.valid?
  end

  test "validates CIN format for private/public limited companies" do
    @org.storefront_config = {
      "legal" => {
        "entity_structure" => "private_limited_company",
        "registration_number" => "INVALID_CIN",
      },
    }
    assert_not @org.valid?
    assert_match(/valid 21-character Corporate Identification Number/i, @org.errors[:storefront_config].join(", "))

    @org.storefront_config = {
      "legal" => {
        "entity_structure" => "private_limited_company",
        "registration_number" => "U74999MH2023PTC123456",
      },
    }
    assert @org.valid?
  end

  test "validates LLPIN format for limited liability partnerships" do
    @org.storefront_config = {
      "legal" => {
        "entity_structure" => "limited_liability_partnership",
        "registration_number" => "INVALID_LLPIN",
      },
    }
    assert_not @org.valid?
    assert_match(/valid LLP Identification Number/i, @org.errors[:storefront_config].join(", "))

    @org.storefront_config = {
      "legal" => {
        "entity_structure" => "limited_liability_partnership",
        "registration_number" => "AAA-1234",
      },
    }
    assert @org.valid?
  end

  test "validates GSTIN format when provided" do
    @org.storefront_config = {
      "legal" => {
        "gstin" => "12345NOT_A_GSTIN",
      },
    }
    assert_not @org.valid?
    assert_match(/valid 15-character GSTIN/i, @org.errors[:storefront_config].join(", "))

    @org.storefront_config = {
      "legal" => {
        "gstin" => "27AAPFU0955K1ZV",
      },
    }
    assert @org.valid?
  end

  test "sanitizes HTML in legal disclosures and uppercases registration numbers" do
    @org.update!(
      storefront_config: {
        "legal" => {
          "legal_entity_name" => "Acme <b>Enterprises</b> <script>alert(1)</script>",
          "registration_number" => "u74999mh2023ptc123456",
          "gstin" => "27aapfu0955k1zv",
          "grievance_officer" => {
            "name" => "Jane <i>Officer</i>",
            "email" => "GRIEVANCE@ACME.TEST",
          },
        },
      }
    )

    saved_legal = @org.reload.storefront_config["legal"]
    assert_equal "Acme Enterprises alert(1)", saved_legal["legal_entity_name"]
    assert_equal "U74999MH2023PTC123456", saved_legal["registration_number"]
    assert_equal "27AAPFU0955K1ZV", saved_legal["gstin"]
    assert_equal "Jane Officer", saved_legal["grievance_officer"]["name"]
  end

  test "the public storefront config includes legal disclosures and configured flags" do
    @org.update!(
      storefront_config: {
        "legal" => {
          "legal_entity_name" => "Acme Retail Private Limited",
          "entity_structure" => "private_limited_company",
          "registration_number" => "U74999MH2023PTC123456",
          "gstin" => "27AAPFU0955K1ZV",
          "registered_address" => "456 Corporate Ave, Mumbai 400001, Maharashtra, India",
          "customer_support_email" => "care@acmeretail.test",
          "customer_support_phone" => "+91 98765 43210",
          "grievance_officer" => {
            "name" => "Rajesh Kumar",
            "designation" => "Nodal Grievance Redressal Officer",
            "email" => "grievance@acmeretail.test",
            "phone" => "+91 98765 43210",
            "address" => "456 Corporate Ave, Mumbai 400001, Maharashtra, India",
          },
        },
      }
    )

    public_cfg = PublicStorefrontConfig.new(@org).as_json
    assert_equal true, public_cfg[:legal_disclosures_configured]
    assert_empty public_cfg[:missing_legal_disclosures]
    assert_equal "Acme Retail Private Limited", public_cfg[:legal]["legal_entity_name"]
    assert_equal "private_limited_company", public_cfg[:legal]["entity_structure"]
    assert_equal "U74999MH2023PTC123456", public_cfg[:legal]["registration_number"]
    assert_equal "Rajesh Kumar", public_cfg[:legal]["grievance_officer"]["name"]
  end

  test "unserviceable PINs must be 3 to 6 digit entries, and delivery days short text" do
    @org.business_settings = { "unserviceable_pincodes" => ["560001", "7440"], "standard_delivery_days" => "2-4 business days" }
    assert @org.valid?, @org.errors.full_messages.to_sentence

    [["abc"], ["12"], ["0123"], ["1234567"], "560001"].each do |bad|
      @org.business_settings = { "unserviceable_pincodes" => bad }
      assert_not @org.valid?, "#{bad.inspect} should be rejected"
    end

    @org.business_settings = { "remote_delivery_days" => "x" * 41 }
    assert_not @org.valid?
  end
end
