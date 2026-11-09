# frozen_string_literal: true

# Outside production, fill in any ENV values missing from the process environment with those
# in backend-api/.env (e.g. when running `bin/rails` directly on the host instead of through
# docker compose, which already injects .env). Existing ENV values always win. Production
# reads configuration from the real environment only.
if !Rails.env.production? && Rails.root.join(".env").exist?
  Rails.root.join(".env").each_line do |line|
    line = line.strip
    next if line.empty? || line.start_with?("#")

    key, val = line.split("=", 2)
    next unless key && val

    ENV[key.strip] ||= val.strip.sub(/\A['"](.*)['"]\z/m, '\1')
  end
end
