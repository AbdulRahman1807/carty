require "test_helper"

class Api::V1::HealthControllerTest < ActionDispatch::IntegrationTest
  test "GET /api/v1/health returns 200 with service health statuses" do
    get api_v1_health_url, as: :json

    assert_response :ok
    json = JSON.parse(response.body)

    assert_equal "healthy", json["status"]
    assert_not_nil json["response_time_ms"]

    services = json["services"]
    assert_equal "up", services["application"]["status"]
    assert_equal "up", services["database"]["status"]
    assert_not_nil services["database"]["latency_ms"]
    assert_equal "up", services["jobs"]["status"]
    assert_equal "up", services["cache"]["status"]
  end

  test "GET /api/v1/health returns 503 when database is unavailable" do
    ActiveRecord::Base.connection.stub(:execute, ->(*) { raise PG::ConnectionBad, "Server closed the connection unexpectedly" }) do
      get api_v1_health_url, as: :json

      assert_response :service_unavailable
      json = JSON.parse(response.body)
      assert_equal "degraded", json["status"]
      assert_equal "down", json["services"]["database"]["status"]
      assert_includes json["services"]["database"]["error"], "Server closed"
    end
  end
end
