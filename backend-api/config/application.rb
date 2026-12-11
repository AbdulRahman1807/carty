require_relative "boot"

require "rails"
# The frameworks the app uses. Not loaded: Action Cable (no real-time channels), Action Mailbox
# (no inbound email) and Action Text (no rich-text fields).
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module BackendApi
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1
    config.active_storage.draw_routes = true

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    # lib/ai_eval: the AI evaluation and benchmark code, loaded only by its rake tasks and tests, so
    # production never loads it.
    config.autoload_lib(ignore: %w[assets tasks ai_eval])
    config.middleware.use ActionDispatch::Cookies
    config.middleware.use ActionDispatch::Session::CookieStore, key: "_auth_api_session"
    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    # Public storefront origin used to build links in emails (password reset, email verification).
    # FRONTEND_URL wins; otherwise derived from APP_PROTOCOL + APP_HOST. Development overrides this.
    config.client_url = ENV["FRONTEND_URL"].presence&.chomp("/") ||
                        "#{ENV.fetch('APP_PROTOCOL', 'https')}://#{ENV.fetch('APP_HOST', 'localhost')}"
  end
end
