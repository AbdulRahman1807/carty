# frozen_string_literal: true

require "test_helper"

class Api::V1::Admin::CouriersControllerTest < ActionDispatch::IntegrationTest
  test "the store team gets every courier in config/couriers.yml, and whether each links to the shipment" do
    [users(:admin), users(:staff)].each do |user|
      get api_v1_admin_couriers_url, headers: auth_headers_for(user), as: :json

      assert_response :success
      couriers = response.parsed_body["data"]
      assert_equal Courier.list.map(&:code), couriers.pluck("code")
      assert_equal({ "code" => "delhivery", "name" => "Delhivery", "links_to_shipment" => true }, couriers.first)
      assert_equal Courier.list.map { |c| c.tracking_url.present? }, couriers.pluck("links_to_shipment")
    end
  end

  test "customers get 403 and nobody signed in gets 401" do
    get api_v1_admin_couriers_url, headers: auth_headers_for(users(:customer)), as: :json
    assert_response :forbidden

    get api_v1_admin_couriers_url, as: :json
    assert_response :unauthorized
  end
end
