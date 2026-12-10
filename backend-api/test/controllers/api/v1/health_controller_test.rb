require "test_helper"

class Api::V1::HealthControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin)
    @customer = users(:customer)
    @admin_headers = auth_headers_for(@admin)
    @customer_headers = auth_headers_for(@customer)
  end

  # ===========================================================================
  # SEC-03: Public Health Endpoint Information Concealment
  # ===========================================================================

  test "GET /api/v1/health returns 200 with minimal status and omits sensitive diagnostic disclosures" do
    get api_v1_health_url, as: :json

    assert_response :ok
    json = response.parsed_body

    assert_equal "healthy", json["status"]
    assert_not_nil json["response_time_ms"]
    assert_nil json["environment"], "Must not disclose Rails environment"
    assert_nil json["diagnostics"], "Must not include privileged diagnostics in public response"

    services = json["services"]
    assert_equal "up", services["application"]["status"]
    assert_nil services["application"]["pid"], "Must not disclose process PID"
    assert_equal "up", services["database"]["status"]
    assert_not_nil services["database"]["latency_ms"]
    assert_equal "up", services["cache"]["status"]
    assert_nil services["cache"]["store"], "Must not disclose internal cache class name"
    assert_equal "up", services["mailer"]["status"]
    assert_nil services["mailer"]["delivery_method"], "Must not disclose internal mailer delivery method"

    # Job subsystem: only operational status must be disclosed
    jobs_service = services["jobs"]
    assert_equal "up", jobs_service["status"]
    assert_nil jobs_service["pending_jobs"], "SEC-03: Public response must NOT disclose pending_jobs"
    assert_nil jobs_service["failed_jobs"], "SEC-03: Public response must NOT disclose failed_jobs"
    assert_nil jobs_service["queue_adapter"], "SEC-03: Public response must NOT disclose queue_adapter"
  end

  # ===========================================================================
  # SEC-03: Privileged Operational Diagnostics Authorization Boundaries
  # ===========================================================================

  test "GET /api/v1/health?diagnostics=true rejects unauthenticated requests with 401" do
    get api_v1_health_url(diagnostics: true), as: :json

    assert_response :unauthorized
    json = response.parsed_body
    assert_equal "unauthorized", json["status"]
    assert_equal "Authentication required for operational diagnostics", json["error"]
    assert_nil json["diagnostics"]
  end

  test "GET /api/v1/health?diagnostics=true rejects non-admin customer with 403" do
    get api_v1_health_url(diagnostics: true), headers: @customer_headers, as: :json

    assert_response :forbidden
    json = response.parsed_body
    assert_equal "forbidden", json["status"]
    assert_equal "Store owner access required for operational diagnostics", json["error"]
    assert_nil json["diagnostics"]
  end

  test "GET /api/v1/health?diagnostics=true grants detailed diagnostics to authorized admin" do
    get api_v1_health_url(diagnostics: true), headers: @admin_headers, as: :json

    assert_response :ok
    json = response.parsed_body
    assert_equal "healthy", json["status"]
    assert json.key?("diagnostics"), "Authorized admin must receive diagnostics payload"

    diagnostics = json["diagnostics"]
    assert diagnostics.key?("jobs")
    assert diagnostics["jobs"].key?("queue_adapter")
    assert diagnostics.key?("cache")
    assert diagnostics["cache"].key?("store")
  end

  # ===========================================================================
  # Liveness vs Readiness Probe Semantics
  # ===========================================================================

  test "GET /api/v1/health?probe=liveness succeeds with 200 even when database is unavailable" do
    ActiveRecord::Base.connection.stub(:execute, ->(*) { raise PG::ConnectionBad, "Server closed the connection unexpectedly" }) do
      get api_v1_health_url(probe: "liveness"), as: :json

      assert_response :ok
      json = response.parsed_body
      assert_equal "healthy", json["status"]
      assert_equal "liveness", json["probe"]
      assert_equal "up", json.dig("services", "application", "status")
      assert_nil json.dig("services", "database"), "Liveness probe must not probe external dependencies"
    end
  end

  test "GET /api/v1/health?probe=readiness marks jobs as down and returns 503 when solid_queue is configured but tables missing" do
    ActiveJob::Base.stub(:queue_adapter_name, "solid_queue") do
      ActiveRecord::Base.connection.stub(:table_exists?, ->(table) { table.to_s == "solid_queue_failed_executions" ? false : true }) do
        get api_v1_health_url(probe: "readiness"), as: :json

        assert_response :service_unavailable
        json = response.parsed_body
        assert_equal "degraded", json["status"]
        assert_equal "readiness", json["probe"]
        assert_equal "down", json.dig("services", "jobs", "status")
        assert_includes json.dig("services", "jobs", "error"), "SolidQueue tables missing or unavailable"
      end

      # Production environment sanitization
      Rails.stub(:env, ActiveSupport::StringInquirer.new("production")) do
        ActiveRecord::Base.connection.stub(:table_exists?, ->(table) { table.to_s == "solid_queue_failed_executions" ? false : true }) do
          get api_v1_health_url(probe: "readiness"), as: :json

          assert_response :service_unavailable
          json = response.parsed_body
          assert_equal "Job queue unavailable", json.dig("services", "jobs", "error")
        end
      end
    end
  end

  test "GET /api/v1/health marks cache degraded and returns 503 when cache write fails" do
    Rails.cache.stub(:write, ->(*) { raise StandardError, "cache write failed" }) do
      get api_v1_health_url, as: :json

      assert_response :service_unavailable
      json = response.parsed_body
      assert_equal "degraded", json["status"]
      assert_equal "degraded", json.dig("services", "cache", "status")
      assert_not_nil json.dig("services", "cache", "error")
    end
  end

  # ===========================================================================
  # Failure & Error Sanitization
  # ===========================================================================

  test "GET /api/v1/health returns 503 when database is unavailable" do
    ActiveRecord::Base.connection.stub(:execute, ->(*) { raise PG::ConnectionBad, "Server closed the connection unexpectedly" }) do
      get api_v1_health_url, as: :json

      assert_response :service_unavailable
      json = response.parsed_body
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
        json = response.parsed_body
        assert_equal "degraded", json["status"]
        assert_equal "down", json["services"]["database"]["status"]
        assert_equal "Database service unavailable", json["services"]["database"]["error"]
        assert_not_includes json["services"]["database"]["error"], "password"
        assert_not_includes json["services"]["database"]["error"], "10.0.1.5"
      end
    end
  end

  # The job processes Solid Queue runs (bin/jobs), last seen `ago`.
  def job_processes(ago:, kinds: %w[Worker Dispatcher Scheduler])
    kinds.each do |kind|
      SolidQueue::Process.create!(kind: kind, last_heartbeat_at: ago.ago, pid: rand(1000..9999), hostname: "worker", name: "#{kind.downcase}-#{SecureRandom.hex(4)}")
    end
  end

  test "readiness reports jobs up only while the worker, dispatcher and scheduler are heartbeating" do
    ActiveJob::Base.stub(:queue_adapter_name, "solid_queue") do
      job_processes(ago: 10.seconds)
      get api_v1_health_url(probe: "readiness"), as: :json
      assert_response :ok
      assert_equal "up", response.parsed_body.dig("services", "jobs", "status")
    end
  end

  test "readiness reports jobs down when no job worker is running, or it stopped heartbeating" do
    ActiveJob::Base.stub(:queue_adapter_name, "solid_queue") do
      get api_v1_health_url(probe: "readiness"), as: :json
      assert_response :service_unavailable
      assert_equal "down", response.parsed_body.dig("services", "jobs", "status")
      assert_includes response.parsed_body.dig("services", "jobs", "error"), "Worker"

      job_processes(ago: SolidQueue.process_alive_threshold + 1.minute)
      get api_v1_health_url(probe: "readiness"), as: :json
      assert_response :service_unavailable

      SolidQueue::Process.delete_all
      job_processes(ago: 10.seconds, kinds: %w[Worker Dispatcher])
      get api_v1_health_url(probe: "readiness"), as: :json
      assert_response :service_unavailable
      assert_includes response.parsed_body.dig("services", "jobs", "error"), "Scheduler"
    end
  end
end
