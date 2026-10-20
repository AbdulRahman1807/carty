# frozen_string_literal: true

require "test_helper"

class ManualTestingDefectsRegressionTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default) # Carty
    @product = products(:tshirt)
  end

  # =========================================================================
  # Investigation B Regression: ProductsController and ProductSearchQuery
  # =========================================================================

  test "products index executes ProductSearchQuery without NameError and returns products under tenant context" do
    get "/api/v1/products", headers: { "X-Tenant-Slug" => @org.slug }

    assert_response :success
    json = JSON.parse(response.body)

    assert json["success"], "Expected response to be successful"
    assert json["data"].is_a?(Hash), "Expected data payload"
    assert json["data"]["data"].is_a?(Array), "Expected products array"
    assert json["data"]["meta"].is_a?(Hash), "Expected pagination metadata"

    # Verify returned product contains expected data structure
    product_names = json["data"]["data"].map { |p| p["name"] }
    assert_includes product_names, @product.name
  end

  test "products autocomplete executes ProductSearchQuery without NameError" do
    get "/api/v1/products/autocomplete",
        params: { q: "Class" },
        headers: { "X-Tenant-Slug" => @org.slug }

    assert_response :success
    json = JSON.parse(response.body)

    assert json["success"]
    assert json["data"].is_a?(Array)
    suggestion = json["data"].find { |s| s["id"] == @product.id }
    assert_not_nil suggestion, "Expected autocomplete suggestion for product"
    assert_equal "Classic Tee", suggestion["name"]
  end

  # =========================================================================
  # Investigation A Regression: Organization status attribute
  # =========================================================================

  test "organization creation supports draft status without unknown attribute error" do
    slug = "reg-store-#{SecureRandom.hex(4)}"

    assert_difference -> { Organization.count } => 1 do
      org = Organization.create!(
        name: "Regression Test Store",
        slug: slug,
        status: "draft",
        is_active: true
      )
      assert_equal "draft", org.status
      assert org.draft?
    end

    persisted_org = Organization.find_by(slug: slug)
    assert_not_nil persisted_org
    assert_equal "draft", persisted_org.status
    assert persisted_org.draft?
  end
end
