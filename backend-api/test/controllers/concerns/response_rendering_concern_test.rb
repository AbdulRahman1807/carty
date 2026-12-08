require "test_helper"

# Every JSON answer a controller gives has the same envelope; these pin it down.
class ResponseRenderingConcernTest < ActionDispatch::IntegrationTest
  class ProbeController < ApplicationController
    allow_unauthenticated_access

    def success = render_success({ id: 1 })
    def success_with_message = render_success(nil, "common.created", "Made it")
    def failure = render_error
    def failure_with_message = render_error("common.forbidden", "Not for you")
    def failure_with_status = render_error(nil, "Out of order", :service_unavailable)
    def failure_with_data = render_error("storefront.draft", data: { organization: { id: 7 } })
    def failure_with_list = render_error("common.operation_failed", ["First", "Second"])
    def record = render_record(Struct.new(:errors).new([]))
    def missing_record = render_record(nil)
    def invalid_record = render_record(User.new.tap(&:validate))
    def unknown_key = render_error("common.no_such_key")
  end

  # Requests the probe's action through a route that exists only for the block.
  def probe(action)
    with_routing do |routes|
      routes.draw { get "/probe", to: "response_rendering_concern_test/probe##{action}" }
      get "/probe"
      yield if block_given?
    end
  end

  test "a success carries the message, the data and the status of its key" do
    probe(:success) do
      assert_response :ok
      assert_equal({ "success" => true, "message" => "Operation successful", "data" => { "id" => 1 } }, response.parsed_body)
    end
  end

  test "a success takes its status from the key and its message can be overridden" do
    probe(:success_with_message) do
      assert_response :created
      assert_equal "Made it", response.parsed_body["message"]
      assert_nil response.parsed_body["data"]
    end
  end

  test "a failure carries only success, error and data" do
    probe(:failure) do
      assert_response :not_found
      assert_equal({ "success" => false, "error" => "Error", "data" => nil }, response.parsed_body)
    end
  end

  test "a failure's message and status can be overridden" do
    probe(:failure_with_message) do
      assert_response :forbidden
      assert_equal "Not for you", response.parsed_body["error"]
    end

    probe(:failure_with_status) do
      assert_response :service_unavailable
      assert_equal "Out of order", response.parsed_body["error"]
    end
  end

  test "a failure can carry data for the client" do
    probe(:failure_with_data) do
      assert_response :forbidden
      assert_equal "Store is currently in draft mode and not open to the public", response.parsed_body["error"]
      assert_equal({ "organization" => { "id" => 7 } }, response.parsed_body["data"])
    end
  end

  test "a failure can list its problems" do
    probe(:failure_with_list) { assert_equal %w[First Second], response.parsed_body["error"] }
  end

  test "render_record answers a saved record with a success" do
    probe(:record) do
      assert_response :ok
      assert_equal true, response.parsed_body["success"]
    end
  end

  test "render_record answers nothing found with a 404" do
    probe(:missing_record) do
      assert_response :not_found
      assert_equal false, response.parsed_body["success"]
    end
  end

  test "render_record answers a record with errors with a 422 naming them" do
    probe(:invalid_record) do
      assert_response :unprocessable_content
      assert_match(/can't be blank/, response.parsed_body["error"])
    end
  end

  test "an unknown response key raises, so a typo can't ship as a silent default" do
    assert_raises(KeyError) { probe(:unknown_key) }
  end
end
