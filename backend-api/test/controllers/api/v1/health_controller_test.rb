require "test_helper"

class Api::V1::HealthControllerTest < ActionDispatch::IntegrationTest
  test "GET /api/v1/health returns 200 with service health statuses and no sensitive disclosure" do
    get api_v1_health_url, as: :json

    assert_response :ok
    json = JSON.parse(response.body)

    assert_equal "healthy", json["status"]
    assert_not_nil json["response_time_ms"]
    assert_nil json["environment"], "Should not disclose environment to unauthenticated visitors"

    services = json["services"]
    assert_equal "up", services["application"]["status"]
    assert_nil services["application"]["pid"], "Should not disclose Process PID"
    assert_equal "up", services["database"]["status"]
    assert_not_nil services["database"]["latency_ms"]
    assert_equal "up", services["jobs"]["status"]
    assert_equal "up", services["cache"]["status"]
  end

  test "GET /api/v1/health reports solid_queue job subsystem status and metrics" do
    get api_v1_health_url, as: :json

    assert_response :ok
    json = JSON.parse(response.body)
    jobs_service = json["services"]["jobs"]

    assert_equal "up", jobs_service["status"]
    assert_equal "solid_queue", jobs_service["queue_adapter"]
    assert jobs_service.key?("pending_jobs")
    assert jobs_service.key?("failed_jobs")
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

  test "GET /api/v1/health in production sanitizes error messages against information disclosure" do
    Rails.stub(:env, ActiveSupport::StringInquirer.new("production")) do
      ActiveRecord::Base.connection.stub(:execute, ->(*) { raise PG::ConnectionBad, "FATAL: password authentication failed for user 'admin' at 10.0.1.5" }) do
        get api_v1_health_url, as: :json

        assert_response :service_unavailable
        json = JSON.parse(response.body)
        assert_equal "degraded", json["status"]
        assert_equal "down", json["services"]["database"]["status"]
        assert_equal "Database service unavailable", json["services"]["database"]["error"]
        assert_not_includes json["services"]["database"]["error"], "password"
        assert_not_includes json["services"]["database"]["error"], "10.0.1.5"
      end
    end
  end
end

