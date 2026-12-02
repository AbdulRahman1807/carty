# frozen_string_literal: true

require "test_helper"

class OrganizationReviewRequestsTest < ActionDispatch::IntegrationTest
  setup { @store = organizations(:default) }

  test "review requests are on unless the store turns them off" do
    assert @store.review_requests_enabled?
    assert_equal true, Organization::DEFAULT_BUSINESS_SETTINGS["review_requests_enabled"]

    @store.update!(business_settings: @store.business_settings.merge("review_requests_enabled" => false))
    assert_not @store.review_requests_enabled?

    @store.update!(business_settings: @store.business_settings.merge("review_requests_enabled" => "false"))
    assert_not @store.review_requests_enabled?, "a form's \"false\" counts as off"

    @store.update!(business_settings: @store.business_settings.merge("review_requests_enabled" => true))
    assert @store.review_requests_enabled?
  end

  test "the owner can switch them off in settings, and staff can't" do
    patch "/api/v1/admin/storefront/config", params: { business_settings: { review_requests_enabled: false } },
                                             headers: auth_headers_for(users(:staff)), as: :json
    assert_response :forbidden
    assert @store.reload.review_requests_enabled?

    patch "/api/v1/admin/storefront/config", params: { business_settings: { review_requests_enabled: false } },
                                             headers: auth_headers_for(users(:admin)), as: :json
    assert_response :success
    assert_not @store.reload.review_requests_enabled?
    assert_equal false, response.parsed_body.dig("data", "business_settings", "review_requests_enabled")
  end
end
