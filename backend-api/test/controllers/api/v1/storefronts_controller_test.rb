# test/controllers/api/v1/storefronts_controller_test.rb
# frozen_string_literal: true

require "test_helper"

class Api::V1::StorefrontsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org_a = organizations(:default) # Carty
    @org_b = Organization.find_or_create_by!(slug: "boutique-b") do |org|
      org.name = "Boutique B"
      org.is_active = true
      org.storefront_config = {
        "store_name" => "Boutique B Store",
        "tagline" => "Exclusive Boutique Styles",
        "theme" => "vibrant",
        "colors" => {
          "primary" => "#ff0055",
          "accent" => "#00e5ff"
        }
      }
      org.business_settings = {
        "shipping_flat_rate" => 75.0,
        "free_shipping_threshold" => 1500.0,
        "return_window_days" => 30
      }
    end

    @admin_a = User.create!(
      name: "Admin Org A",
      email_address: "admin_a_storefront@example.com",
      password: "password123",
      role: "admin",
      organization: @org_a,
      email_verified_at: Time.current
    )

    @admin_b = User.create!(
      name: "Admin Org B",
      email_address: "admin_b_storefront@example.com",
      password: "password123",
      role: "admin",
      organization: @org_b,
      email_verified_at: Time.current
    )

    @user_a = User.create!(
      name: "Customer Org A",
      email_address: "customer_a_storefront@example.com",
      password: "password123",
      role: "customer",
      organization: @org_a
    )
  end

  # =========================================================================
  # 1. Public Storefront Configuration Endpoint
  # =========================================================================

  test "public show returns default storefront configuration for organization" do
    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => @org_a.slug }

    assert_response :ok
    json = JSON.parse(response.body)

    assert json["success"]
    assert_equal @org_a.id, json["data"]["organization"]["id"]
    assert_equal @org_a.name, json["data"]["organization"]["name"]

    config = json["data"]["storefront_config"]
    assert_equal "Carty", config["store_name"]
    assert_equal "modern", config["theme"]
    assert_equal "#7c3aed", config["colors"]["primary"]
    assert_equal "Inter", config["typography"]["font_family"]
    assert_equal 999.0, config["policies"]["free_shipping_threshold"]
    assert_equal 14, config["policies"]["return_window_days"]
  end

  test "two organizations have different storefront configurations" do
    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => @org_a.slug }
    assert_response :ok
    json_a = JSON.parse(response.body)["data"]["storefront_config"]

    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => @org_b.slug }
    assert_response :ok
    json_b = JSON.parse(response.body)["data"]["storefront_config"]

    assert_equal "Carty", json_a["store_name"]
    assert_equal "Boutique B Store", json_b["store_name"]
    assert_equal "modern", json_a["theme"]
    assert_equal "vibrant", json_b["theme"]
    assert_equal "#7c3aed", json_a["colors"]["primary"]
    assert_equal "#ff0055", json_b["colors"]["primary"]
    assert_equal 14, json_a["policies"]["return_window_days"]
    assert_equal 30, json_b["policies"]["return_window_days"]
  end

  test "public configuration never exposes private credentials or internal keys" do
    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => @org_a.slug }
    assert_response :ok

    body_str = response.body.downcase
    refute_includes body_str, "razorpay"
    refute_includes body_str, "secret"
    refute_includes body_str, "password"
    refute_includes body_str, "webhook"
    refute_includes body_str, "private_key"
    refute_includes body_str, "jwt"
  end

  test "request without tenant header succeeds and loads store configuration" do
    get "/api/v1/storefront/config"
    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal true, json["success"]
    assert_equal @org_a.name, json["data"]["organization"]["name"]
  end

  test "nonexistent tenant slug fails safely with 404" do
    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => "nonexistent-store-slug" }
    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
  end

  test "inactive tenant fails safely" do
    inactive_org = Organization.create!(name: "Inactive Shop", slug: "inactive-shop", is_active: false)
    get "/api/v1/storefront/config", headers: { "X-Tenant-Slug" => inactive_org.slug }
    assert_includes [403, 404], response.status
  end

  # =========================================================================
  # 2. Merchant Admin Show & Authorization
  # =========================================================================

  test "admin can view full configuration including business settings for their store" do
    get "/api/v1/admin/storefront/config", headers: auth_headers_for(@admin_a)

    assert_response :ok
    json = JSON.parse(response.body)
    assert json["success"]
    assert_equal @org_a.id, json["data"]["organization"]["id"]
    assert_not_nil json["data"]["business_settings"]
    assert_equal 50.0, json["data"]["business_settings"]["shipping_flat_rate"].to_f
  end

  test "cross-tenant admin is forbidden from viewing other store admin configuration" do
    # Admin B attempts to access Store A's admin config using Store A header
    headers = auth_headers_for(@admin_b).merge("X-Tenant-Slug" => @org_a.slug)
    get "/api/v1/admin/storefront/config", headers: headers

    assert_response :forbidden
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
  end

  test "customer role cannot access admin storefront configuration" do
    get "/api/v1/admin/storefront/config", headers: auth_headers_for(@user_a)
    assert_response :forbidden
  end

  test "unauthenticated user cannot access admin storefront configuration" do
    get "/api/v1/admin/storefront/config", headers: { "X-Tenant-Slug" => @org_a.slug }
    assert_response :unauthorized
  end

  # =========================================================================
  # 3. Merchant Admin Update & Authorization
  # =========================================================================

  test "admin can update storefront configuration and business settings" do
    patch_payload = {
      storefront_config: {
        store_name: "Carty Premium",
        tagline: "Elevated Living",
        theme: "classic",
        colors: {
          primary: "#1e3a8a",
          accent: "#f59e0b"
        },
        typography: {
          font_family: "Outfit",
          heading_font: "Playfair Display"
        }
      },
      business_settings: {
        shipping_flat_rate: 60.0,
        free_shipping_threshold: 1200.0,
        return_window_days: 21
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :ok
    json = JSON.parse(response.body)
    assert json["success"]

    @org_a.reload
    assert_equal "Carty Premium", @org_a.effective_storefront_config["store_name"]
    assert_equal "classic", @org_a.effective_storefront_config["theme"]
    assert_equal "#1e3a8a", @org_a.effective_storefront_config["colors"]["primary"]
    assert_equal 60.0, @org_a.effective_business_settings["shipping_flat_rate"].to_f
    assert_equal 21, @org_a.effective_business_settings["return_window_days"].to_i
  end

  test "cross-tenant admin cannot update other store configuration" do
    patch_payload = {
      storefront_config: {
        store_name: "Hacked Store Name"
      }
    }

    # Admin B tries to update Store A
    headers = auth_headers_for(@admin_b).merge("X-Tenant-Slug" => @org_a.slug)
    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: headers

    assert_response :forbidden
    @org_a.reload
    refute_equal "Hacked Store Name", @org_a.name
  end

  # =========================================================================
  # 4. Input Validation & CSS/XSS Sanitization
  # =========================================================================

  test "invalid color format or CSS injection attempt is rejected" do
    patch_payload = {
      storefront_config: {
        colors: {
          primary: "red; background: url(http://attacker.com/leak)"
        }
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
    assert_match(/colors\.primary must be a valid hex color code/, json["errors"].join)
  end

  test "disallowed font or theme is rejected" do
    patch_payload = {
      storefront_config: {
        theme: "unsafe_unknown_theme",
        typography: {
          font_family: "Comic Sans MS"
        }
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
  end

  test "javascript URL in logo_url or navigation path is rejected" do
    patch_payload = {
      storefront_config: {
        logo_url: "javascript:alert('xss')",
        navigation: [
          { label: "Malicious", path: "javascript:stealCookies()" }
        ]
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :unprocessable_entity
  end

  test "HTML tags in store name and tagline are stripped cleanly" do
    patch_payload = {
      storefront_config: {
        store_name: "Carty <script>alert(1)</script> Store",
        tagline: "<b>Bold</b> fashion"
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :ok
    @org_a.reload
    assert_equal "Carty alert(1) Store", @org_a.effective_storefront_config["store_name"]
    assert_equal "Bold fashion", @org_a.effective_storefront_config["tagline"]
  end

  test "invalid business settings like negative shipping or return window > 90 are rejected" do
    patch_payload = {
      business_settings: {
        shipping_flat_rate: -10.0,
        return_window_days: 150
      }
    }

    patch "/api/v1/admin/storefront/config",
          params: patch_payload,
          as: :json,
          headers: auth_headers_for(@admin_a)

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_match(/shipping_flat_rate must be non-negative/i, json["errors"].join)
    assert_match(/return_window_days must be an integer between 0 and 90/i, json["errors"].join)
  end
end
