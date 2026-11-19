
Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    if Rails.env.production?
      allowed_origins = ENV.fetch("ALLOWED_ORIGINS", "").split(",").map(&:strip).reject(&:empty?)
      if allowed_origins.present?
        origins(*allowed_origins)
      else
        # Fail safe: when ALLOWED_ORIGINS is missing or empty in production, deny all cross-origin requests
        origins { false }
      end
    else
      allowed_origins = ENV.fetch("ALLOWED_ORIGINS", "http://localhost:5173,http://127.0.0.1:5173,http://localhost:3000")
                           .split(",").map(&:strip).reject(&:empty?)
      origins(*allowed_origins)
    end

    resource "*",
             headers: :any,
             methods: [:get, :post, :put, :patch, :delete, :options, :head],
             credentials: true
  end
end
