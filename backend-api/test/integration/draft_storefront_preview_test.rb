# frozen_string_literal: true

require "test_helper"

class DraftStorefrontPreviewTest < ActionDispatch::IntegrationTest
  setup do
    # Create Draft Tenant Org A with an admin and products
    @org_a = Organization.create!(
      name: "Alpha Draft Apparel",
      slug: "alpha-draft",
      status: "draft",
      is_active: true
    )
    @admin_a = User.create!(
      name: "Admin Alpha",
      email_address: "admin@alpha.test",
      password: "password123",
      role: "admin",
      organization: @org_a,
      email_verified_at: Time.current
    )
    @cat_a = Category.create!(name: "Alpha Gear", organization: @org_a)
    @prod_a = Product.new(
      name: "Alpha Jacket",
      status: "active",
      organization: @org_a,
      category: @cat_a
    )
    @prod_a.variants.build(name: "Standard", price: 499.0, stock: 10, sku: "ALPHA-JCK-1")
    @prod_a.save!

    # Create Draft Tenant Org B with an admin
    @org_b = Organization.create!(
      name: "Beta Draft Goods",
      slug: "beta-draft",
      status: "draft",
      is_active: true
    )
    @admin_b = User.create!(
      name: "Admin Beta",
      email_address: "admin@beta.test",
      password: "password123",
      role: "admin",
      organization: @org_b,
      email_verified_at: Time.current
    )

    # Create Published Tenant Org C with products
    @org_c = Organization.create!(
      name: "Gamma Published Brand",
      slug: "gamma-published",
      status: "published",
      is_active: true
    )
    @cat_c = Category.create!(name: "Gamma Apparel", organization: @org_c)
    @prod_c = Product.new(
      name: "Gamma Sneakers",
      status: "active",
      organization: @org_c,
      category: @cat_c
    )
    @prod_c.variants.build(name: "Size 10", price: 799.0, stock: 5, sku: "GAMMA-SNK-1")
    @prod_c.save!
  end

  # Helper for JWT auth headers
  def auth_headers_for(user)
    token = JsonWebToken.encode(user_id: user.id, org_id: user.org_id, role: user.role)
    { "Authorization" => "Bearer #{token}" }
  end

  # 1. Authorized Draft Preview (via query parameter: preview_store_slug and legacy preview_tenant_slug)
  test "authorized draft store admin can preview products via preview_store_slug query param" do
    get api_v1_products_url(preview_store_slug: @org_a.slug),
        headers: auth_headers_for(@admin_a),
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    products = json["data"]["data"]
    assert_equal 1, products.length
    assert_equal "Alpha Jacket", products.first["name"]
  end

  test "authorized draft store admin can preview products via preview_tenant_slug query param" do
    get api_v1_products_url(preview_tenant_slug: @org_a.slug),
        headers: auth_headers_for(@admin_a),
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    products = json["data"]["data"]
    assert_equal 1, products.length
    assert_equal "Alpha Jacket", products.first["name"]
  end

  # 2. Authorized Draft Preview (via X-Preview-Store-Slug and X-Preview-Tenant-Slug header)
  test "authorized draft store admin can preview products via X-Preview-Store-Slug header" do
    headers = auth_headers_for(@admin_a).merge("X-Preview-Store-Slug" => @org_a.slug)
    get api_v1_products_url, headers: headers, as: :json

    assert_response :success
    json = JSON.parse(response.body)
    products = json["data"]["data"]
    assert_equal 1, products.length
    assert_equal "Alpha Jacket", products.first["name"]
  end

  # 2. Authorized Draft Preview (via X-Preview-Tenant-Slug header)
  test "authorized draft store admin can preview products via X-Preview-Tenant-Slug header" do
    headers = auth_headers_for(@admin_a).merge("X-Preview-Tenant-Slug" => @org_a.slug)
    get api_v1_products_url, headers: headers, as: :json

    assert_response :success
    json = JSON.parse(response.body)
    products = json["data"]["data"]
    assert_equal 1, products.length
    assert_equal "Alpha Jacket", products.first["name"]
  end

  # 3. Unauthenticated Draft Preview Rejected
  test "unauthenticated visitor cannot preview draft store products" do
    # Attempt via query param
    get api_v1_products_url(preview_tenant_slug: @org_a.slug), as: :json
    assert_response :not_found
    json = JSON.parse(response.body)
    assert_match(/store not found/i, json["error"])

    # Attempt via header
    get api_v1_products_url, headers: { "X-Preview-Tenant-Slug" => @org_a.slug }, as: :json
    assert_response :not_found
    json = JSON.parse(response.body)
    assert_match(/store not found/i, json["error"])
  end

  # 4. Cross-Tenant Preview Rejected
  test "admin of tenant B cannot preview draft store of tenant A" do
    headers = auth_headers_for(@admin_b).merge("X-Preview-Tenant-Slug" => @org_a.slug)
    get api_v1_products_url, headers: headers, as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_match(/store not found/i, json["error"])

    # Attempt via query param
    get api_v1_products_url(preview_tenant_slug: @org_a.slug),
        headers: auth_headers_for(@admin_b),
        as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_match(/store not found/i, json["error"])
  end

  # 5. Non-Existent Preview Slug Returns 404
  test "preview with non-existent tenant slug returns 404 not found" do
    headers = auth_headers_for(@admin_a).merge("X-Preview-Tenant-Slug" => "non-existent-slug-xyz")
    get api_v1_products_url, headers: headers, as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_match(/store not found/i, json["error"])
  end

  # 6. Published Storefront Browsing by Public Visitors
  test "public visitors can browse published storefront products normally" do
    # When requesting published tenant via dev override header
    get api_v1_products_url, headers: { "X-Tenant-Slug" => @org_c.slug }, as: :json

    assert_response :success
    json = JSON.parse(response.body)
    products = json["data"]["data"]
    assert_equal 1, products.length
    assert_equal "Gamma Sneakers", products.first["name"]
  end

  # 7. Public Visitors Blocked from Draft Storefront via Normal Tenant Header
  test "public visitors are blocked from browsing draft store products without authorized preview" do
    get api_v1_products_url, headers: { "X-Tenant-Slug" => @org_a.slug }, as: :json

    assert_response :forbidden
    json = JSON.parse(response.body)
    assert_match(/draft mode/i, json["error"])
  end

  # 8. Requests without Preview Parameters Preserve Normal Browsing
  test "requests without preview parameters operate normally without preview interference" do
    get api_v1_products_url, as: :json
    assert_response :success
  end
end
