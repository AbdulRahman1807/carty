ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
    def auth_headers_for(user)
      token = JsonWebToken.encode(
        user_id: user.id,
        org_id: user.org_id,
        tenant_slug: user.organization&.slug,
        role: user.role
      )
      headers = { "Authorization" => "Bearer #{token}" }
      headers["X-Tenant-Slug"] = user.organization.slug if user&.organization&.slug.present?
      headers
    end
  end
end

module ActionDispatch
  module Integration
    class Session
      alias_method :orig_process, :process

      def process(method, path, **args)
        args[:headers] ||= {}
        has_auth = args[:headers]["Authorization"].present? || args[:headers]["HTTP_AUTHORIZATION"].present?
        is_default_host = host == "www.example.com" || host == "127.0.0.1" || host == "localhost"
        is_session_path = path.to_s.include?("login") || path.to_s.include?("session") || path.to_s.include?("refresh")
        is_preview = args[:headers].key?("X-Preview-Store-Slug") || args[:headers].key?("HTTP_X_PREVIEW_STORE_SLUG") ||
                     args[:headers].key?("X-Preview-Tenant-Slug") || args[:headers].key?("HTTP_X_PREVIEW_TENANT_SLUG") ||
                     (args[:params].is_a?(Hash) && (args[:params][:preview_store_slug].present? || args[:params][:preview_tenant_slug].present?)) ||
                     path.to_s.include?("preview_store_slug") || path.to_s.include?("preview_tenant_slug")
        if !has_auth && is_default_host && !is_session_path && !is_preview &&
           !args[:headers].key?("X-Store-Slug") && !args[:headers].key?("HTTP_X_STORE_SLUG") &&
           !args[:headers].key?("X-Tenant-Slug") && !args[:headers].key?("HTTP_X_TENANT_SLUG")
          unless @disable_default_tenant
            args[:headers]["X-Store-Slug"] = "carty"
            args[:headers]["X-Tenant-Slug"] = "carty"
          end
        end
        orig_process(method, path, **args)
      end
    end
  end

  class IntegrationTest
    def without_tenant(&block)
      sess = integration_session
      sess.instance_variable_set(:@disable_default_tenant, true)
      yield
    ensure
      sess&.instance_variable_set(:@disable_default_tenant, false)
    end

    def tenant_headers_for(tenant, user = nil)
      slug = tenant.is_a?(Organization) ? tenant.slug : tenant.to_s
      headers = { "X-Tenant-Slug" => slug }
      headers.merge!(auth_headers_for(user)) if user
      headers
    end
  end
end



