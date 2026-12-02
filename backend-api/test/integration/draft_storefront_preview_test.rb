# frozen_string_literal: true

require "test_helper"

# While the store is a draft, its team previews it signed in; everyone else is refused.
class DraftStorefrontPreviewTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @store.update!(status: "draft")
    @owner = users(:admin)
    @customer = users(:customer)
  end

  test "the store team sees a draft store's products" do
    get api_v1_products_url, headers: auth_headers_for(@owner), as: :json

    assert_response :success
    assert_includes response.parsed_body.dig("data", "data").pluck("name"), products(:tshirt).name
  end

  test "visitors and customers are refused a draft store's products" do
    get api_v1_products_url, as: :json
    assert_response :forbidden

    get api_v1_products_url, headers: auth_headers_for(@customer), as: :json
    assert_response :forbidden
  end

  test "a request can't pick another store: store headers and preview parameters are ignored" do
    other = Organization.create!(name: "Other", slug: "other-store", status: "published", is_active: true)

    get api_v1_products_url(preview_store_slug: other.slug), headers: { "X-Store-Slug" => other.slug }, as: :json
    assert_response :forbidden, "still the draft deployment store"

    @store.update!(status: "published")
    get api_v1_storefront_config_url, headers: { "X-Tenant-Slug" => other.slug }, as: :json
    assert_response :success
    assert_equal @store.slug, response.parsed_body.dig("data", "organization", "slug")
  end
end
