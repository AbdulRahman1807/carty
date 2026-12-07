# frozen_string_literal: true

require "test_helper"

# Production logs one JSON line per request (lograge, config/environments/production.rb), made from
# the request's instrumentation payload. These are the fields ApplicationController adds to it.
class RequestLogPayloadTest < ActionDispatch::IntegrationTest
  def payload_of_request
    payloads = []
    callback = ->(*, payload) { payloads << payload }
    ActiveSupport::Notifications.subscribed(callback, "process_action.action_controller") { yield }
    payloads.last
  end

  test "a signed-in request logs who made it, with the request id and the client address" do
    user = users(:admin)
    payload = payload_of_request { get api_v1_me_url, headers: auth_headers_for(user) }

    assert_equal user.id, payload[:user_id]
    assert_equal response.headers["X-Request-Id"], payload[:request_id]
    assert_equal "127.0.0.1", payload[:remote_ip]
  end

  test "a guest's request has no user id" do
    payload = payload_of_request { get api_v1_product_url(products(:tshirt).slug) }

    assert_nil payload[:user_id]
    assert payload[:request_id].present?
  end
end
