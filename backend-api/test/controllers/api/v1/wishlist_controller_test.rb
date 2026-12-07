require "test_helper"

class Api::V1::WishlistControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:customer)
    @other_user = User.create!(
      email_address: "other_wishlist@example.com",
      password: "password123",
      role: "customer",
      organization: organizations(:default)
    )
    @product = products(:tshirt)
  end

  test "the wishlist needs a signed-in customer" do
    get "/api/v1/wishlist"
    assert_response :unauthorized

    put "/api/v1/wishlist/#{@product.id}"
    assert_response :unauthorized
    assert_equal 0, WishlistItem.count
  end

  test "a product is added once however many times it is saved" do
    2.times do
      put "/api/v1/wishlist/#{@product.id}", headers: auth_headers_for(@user)
      assert_response :success
    end

    assert_equal [@product.id], @user.wishlist_items.pluck(:product_id)
  end

  test "the list holds only the customer's own products, newest first" do
    other_product = Product.new(organization: @product.organization, name: "Second wishlist product", status: "active")
    other_product.save!(validate: false)
    @user.wishlist_items.create!(product: @product, created_at: 2.days.ago)
    @user.wishlist_items.create!(product: other_product, created_at: 1.day.ago)
    @other_user.wishlist_items.create!(product: @product)

    get "/api/v1/wishlist", headers: auth_headers_for(@user)

    assert_response :success
    assert_equal [other_product.id, @product.id], response.parsed_body["data"].pluck("id")

    get "/api/v1/wishlist", headers: auth_headers_for(@other_user)
    assert_equal [@product.id], response.parsed_body["data"].pluck("id")
  end

  test "a product that is no longer on sale drops off the list but stays saved" do
    @user.wishlist_items.create!(product: @product)
    @product.update_columns(status: "draft")

    get "/api/v1/wishlist", headers: auth_headers_for(@user)
    assert_response :success
    assert_empty response.parsed_body["data"]
    assert_equal 1, @user.wishlist_items.count
  end

  test "a product that isn't on sale can't be added" do
    @product.update_columns(status: "draft")

    put "/api/v1/wishlist/#{@product.id}", headers: auth_headers_for(@user)
    assert_response :not_found

    put "/api/v1/wishlist/0", headers: auth_headers_for(@user)
    assert_response :not_found
    assert_equal 0, WishlistItem.count
  end

  test "removing is idempotent and leaves other customers' lists alone" do
    @user.wishlist_items.create!(product: @product)
    @other_user.wishlist_items.create!(product: @product)

    2.times do
      delete "/api/v1/wishlist/#{@product.id}", headers: auth_headers_for(@user)
      assert_response :success
    end

    assert_equal 0, @user.wishlist_items.count
    assert_equal 1, @other_user.wishlist_items.count
  end

  test "deleting a product removes it from every wishlist" do
    @user.wishlist_items.create!(product: @product)

    assert_difference("WishlistItem.count", -1) do
      @product.destroy!
    end
  end

  test "deleting a customer's account empties their wishlist" do
    @other_user.wishlist_items.create!(product: @product)
    @user.wishlist_items.create!(product: @product)

    assert_difference("WishlistItem.count", -1) do
      assert @other_user.anonymize_account!
    end
    assert_equal 1, @user.wishlist_items.count
  end
end
