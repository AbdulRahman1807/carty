# frozen_string_literal: true

# A store's visual theme (colours, fonts, homepage layout) is maintained by whoever builds and
# deploys the store, not by the client in the admin panel. Each client's theme lives in the
# repo as config/themes/<name>.json, so it's version-controlled and reviewable, and is applied
# to the store's database settings with:
#
#   bin/rails "store:apply_theme[acme]"            # config/themes/acme.json
#   bin/rails "store:export_theme[acme]"           # writes the store's current theme there
#
# The storefront keeps reading the theme at runtime, so no per-client frontend build is needed.
class StoreTheme
  class InvalidTheme < StandardError; end

  KEYS = %w[theme colors typography layout].freeze
  THEMES_DIR = Rails.root.join("config/themes")

  class << self
    def path_for(name_or_path)
      given = Pathname.new(name_or_path.to_s)
      return given if given.extname == ".json" && given.exist?

      THEMES_DIR.join("#{name_or_path}.json")
    end

    # Parses a theme file and checks its shape. Values (hex colours etc.) are validated by
    # Organization when applied, so a bad file is rejected without changing the store.
    def load(name_or_path)
      path = path_for(name_or_path)
      raise InvalidTheme, "Theme file not found: #{path}" unless path.exist?

      data = JSON.parse(path.read)
      raise InvalidTheme, "#{path}: must contain a JSON object" unless data.is_a?(Hash)

      unknown = data.keys - KEYS
      raise InvalidTheme, "#{path}: unknown keys #{unknown.join(', ')} (allowed: #{KEYS.join(', ')})" if unknown.any?

      layout_keys = Organization::DEFAULT_STOREFRONT_CONFIG["layout"].keys
      bad_layout = (data["layout"].is_a?(Hash) ? data["layout"].keys : []) - layout_keys
      raise InvalidTheme, "#{path}: unknown layout keys #{bad_layout.join(', ')}" if bad_layout.any?

      data
    rescue JSON::ParserError => e
      raise InvalidTheme, "#{path}: invalid JSON (#{e.message})"
    end

    def apply!(organization, theme)
      config = (organization.storefront_config || {}).deep_dup
      theme.slice(*KEYS).each { |key, value| config[key] = value }
      organization.storefront_config = config
      organization.save!
    end

    def export(organization)
      theme = organization.effective_storefront_config.slice(*KEYS)
      theme["layout"] = theme["layout"].to_h.slice(*Organization::DEFAULT_STOREFRONT_CONFIG["layout"].keys)
      theme
    end
  end
end
