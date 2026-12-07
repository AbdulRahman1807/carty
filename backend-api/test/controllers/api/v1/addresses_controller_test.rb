require "test_helper"

class Api::V1::AddressesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @admin = users(:admin)
    @other_user = User.create!(
      email_address: "other_customer_address@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  # =========================================================================
  # 1. CRUD SUCCESS CASES & SERVER-SIDE OWNERSHIP
  # =========================================================================

  test "POST /api/v1/addresses creates an address with server-enforced ownership" do
    assert_difference("Address.count", 1) do
      post "/api/v1/addresses",
           params: {
             address: {
               full_name: "Rahul Sharma",
               phone_number: "9876543210",
               address_line_1: "Flat 402, Sunshine Apts",
               address_line_2: "Bandra West",
               city: "Mumbai",
               state: "Maharashtra",
               postal_code: "400050",
               country: "IN",
               user_id: 999999, # MUST be ignored
               org_id: 999999,   # MUST be ignored
             },
           },
           headers: auth_headers_for(@user),
           as: :json
    end

    assert_response :created
    body = response.parsed_body
    assert_equal true, body["success"]
    assert_equal "Rahul Sharma", body["data"]["full_name"]
    assert_equal "400050", body["data"]["postal_code"]
    # Automatically made default because it's first shipping address
    assert_equal true, body["data"]["is_default"]

    created_addr = Address.last
    assert_equal @user.id, created_addr.user_id
    assert_equal @org.id, created_addr.org_id
  end

  test "GET /api/v1/addresses lists only the current user's addresses" do
    addr_1 = Address.create!(
      user: @user, full_name: "User Home", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050", is_default: true
    )
    # Other user's address (must NOT appear)
    Address.create!(
      user: @other_user, full_name: "Other Home", phone_number: "9876543210",
      address_line_1: "Other Street", city: "Delhi", state: "Delhi",
      postal_code: "110001", is_default: true
    )

    get "/api/v1/addresses", headers: auth_headers_for(@user)
    assert_response :success
    body = response.parsed_body
    assert_equal 1, body["data"].length
    assert_equal addr_1.id, body["data"].first["id"]
  end

  test "GET /api/v1/addresses/:id retrieves user's address" do
    addr = Address.create!(
      user: @user, full_name: "User Home", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    get "/api/v1/addresses/#{addr.id}", headers: auth_headers_for(@user)
    assert_response :success
    body = response.parsed_body
    assert_equal addr.id, body["data"]["id"]
    assert_equal "User Home", body["data"]["full_name"]
  end

  test "PATCH /api/v1/addresses/:id updates user's address" do
    addr = Address.create!(
      user: @user, full_name: "User Home", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    patch "/api/v1/addresses/#{addr.id}",
          params: { address: { full_name: "Updated Name", city: "Pune" } },
          headers: auth_headers_for(@user),
          as: :json

    assert_response :success
    body = response.parsed_body
    assert_equal "Updated Name", body["data"]["full_name"]
    assert_equal "Pune", body["data"]["city"]
    assert_equal "Updated Name", addr.reload.full_name
  end

  test "DELETE /api/v1/addresses/:id deletes user's address" do
    addr = Address.create!(
      user: @user, full_name: "User Home", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    assert_difference("Address.count", -1) do
      delete "/api/v1/addresses/#{addr.id}", headers: auth_headers_for(@user)
    end
    assert_response :success
  end

  test "PATCH /api/v1/addresses/:id/set_default updates default address" do
    addr_1 = Address.create!(
      user: @user, full_name: "Home", phone_number: "9876543210",
      address_line_1: "Home", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050", is_default: true
    )
    addr_2 = Address.create!(
      user: @user, full_name: "Office", phone_number: "9876543210",
      address_line_1: "Office", city: "Mumbai", state: "Maharashtra",
      postal_code: "400051", is_default: false
    )

    patch "/api/v1/addresses/#{addr_2.id}/set_default", headers: auth_headers_for(@user)
    assert_response :success

    assert_not addr_1.reload.is_default
    assert addr_2.reload.is_default
  end

  # =========================================================================
  # 2. CROSS-USER AUTHORIZATION & SECURITY
  # =========================================================================

  test "prevents user from accessing or modifying another user's address" do
    other_addr = Address.create!(
      user: @other_user, full_name: "Secret", phone_number: "9876543210",
      address_line_1: "Secret St", city: "Delhi", state: "Delhi",
      postal_code: "110001"
    )

    # Show attempt
    get "/api/v1/addresses/#{other_addr.id}", headers: auth_headers_for(@user)
    assert_response :not_found

    # Update attempt
    patch "/api/v1/addresses/#{other_addr.id}",
          params: { address: { full_name: "Hacked" } },
          headers: auth_headers_for(@user),
          as: :json
    assert_response :not_found
    assert_equal "Secret", other_addr.reload.full_name

    # Set default attempt
    patch "/api/v1/addresses/#{other_addr.id}/set_default", headers: auth_headers_for(@user)
    assert_response :not_found

    # Delete attempt
    assert_no_difference("Address.count") do
      delete "/api/v1/addresses/#{other_addr.id}", headers: auth_headers_for(@user)
    end
    assert_response :not_found
  end

  test "rejects unauthenticated requests to addresses endpoints" do
    get "/api/v1/addresses"
    assert_response :unauthorized

    post "/api/v1/addresses", params: { address: { full_name: "Anon" } }, as: :json
    assert_response :unauthorized
  end

  # =========================================================================
  # 3. HISTORICAL ORDER ADDRESS PRESERVATION
  # =========================================================================

  test "an order is placed with a saved address chosen inside the order, as checkout sends it" do
    saved_addr = Address.create!(
      user: @user, full_name: "Rahul Sharma", phone_number: "9876543210",
      address_line_1: "Original Street 123", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    post "/api/v1/orders",
         params: {
           order: { address_id: saved_addr.id },
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    assert_includes Order.find(response.parsed_body["data"]["id"]).shipping_address, "Original Street 123"
  end

  test "editing or deleting a saved address preserves historical order addresses" do
    saved_addr = Address.create!(
      user: @user, full_name: "Rahul Sharma", phone_number: "9876543210",
      address_line_1: "Original Street 123", city: "Mumbai", state: "Maharashtra",
      postal_code: "400050"
    )

    # Create order using saved address_id
    post "/api/v1/orders",
         params: {
           address_id: saved_addr.id,
           items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }],
         },
         headers: auth_headers_for(@user),
         as: :json

    assert_response :created
    order_id = response.parsed_body["data"]["id"]
    order = Order.find(order_id)
    assert_includes order.shipping_address, "Original Street 123"

    # Modify the saved address
    saved_addr.update!(address_line_1: "Changed Address 999", city: "Pune")

    # Order address snapshot MUST NOT change
    assert_includes order.reload.shipping_address, "Original Street 123"
    assert_not_includes order.shipping_address, "Changed Address 999"

    # Delete the saved address
    saved_addr.destroy!

    # Order and its historical address snapshot MUST remain completely intact
    assert Order.exists?(order.id)
    assert_includes order.reload.shipping_address, "Original Street 123"
  end
end
