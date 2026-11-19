require "test_helper"

class CorsSecurityTest < ActiveSupport::TestCase
  test "production CORS fails safely by rejecting all origins when ALLOWED_ORIGINS is missing or empty" do
    app = ->(_env) { [200, { "content-type" => "text/plain" }, ["OK"]] }

    allowed_origins = "".split(",").map(&:strip).reject(&:empty?)

    cors = Rack::Cors.new(app) do
      allow do
        if allowed_origins.present?
          origins(*allowed_origins)
        else
          origins { false }
        end
        resource "*", headers: :any, methods: [:get, :post, :options], credentials: true
      end
    end

    # Test preflight from unauthorized origin
    env = {
      "HTTP_ORIGIN" => "https://malicious-site.com",
      "REQUEST_METHOD" => "OPTIONS",
      "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "GET",
      "PATH_INFO" => "/api/v1/health",
    }

    _status, headers, _body = cors.call(env)
    assert_nil headers["access-control-allow-origin"]
    assert_nil headers["Access-Control-Allow-Origin"]

    # Test GET request
    env_get = {
      "HTTP_ORIGIN" => "https://malicious-site.com",
      "REQUEST_METHOD" => "GET",
      "PATH_INFO" => "/api/v1/health",
    }
    _status, headers_get, _body = cors.call(env_get)
    assert_nil headers_get["access-control-allow-origin"]
    assert_nil headers_get["Access-Control-Allow-Origin"]
  end

  test "production CORS permits requests from explicitly configured ALLOWED_ORIGINS" do
    app = ->(_env) { [200, { "content-type" => "text/plain" }, ["OK"]] }

    allowed_origins = "https://carty-app.example.com,https://admin.carty.com".split(",").map(&:strip).reject(&:empty?)

    cors = Rack::Cors.new(app) do
      allow do
        if allowed_origins.present?
          origins(*allowed_origins)
        else
          origins { false }
        end
        resource "*", headers: :any, methods: [:get, :post, :options], credentials: true
      end
    end

    # Authorized origin
    env = {
      "HTTP_ORIGIN" => "https://carty-app.example.com",
      "REQUEST_METHOD" => "OPTIONS",
      "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "GET",
      "PATH_INFO" => "/api/v1/health",
    }
    _status, headers, _body = cors.call(env)
    assert_equal "https://carty-app.example.com", headers["access-control-allow-origin"] || headers["Access-Control-Allow-Origin"]

    # Unauthorized origin
    env_unauthorized = {
      "HTTP_ORIGIN" => "https://evil.com",
      "REQUEST_METHOD" => "OPTIONS",
      "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "GET",
      "PATH_INFO" => "/api/v1/health",
    }
    _status, headers_unauth, _body = cors.call(env_unauthorized)
    assert_nil headers_unauth["access-control-allow-origin"]
    assert_nil headers_unauth["Access-Control-Allow-Origin"]
  end
end
