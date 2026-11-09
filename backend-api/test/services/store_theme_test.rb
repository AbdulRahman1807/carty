require "test_helper"

# Themes live in config/themes/*.json and are applied by the developer (store:apply_theme).
class StoreThemeTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @dir = Dir.mktmpdir
  end

  teardown { FileUtils.remove_entry(@dir) }

  def theme_file(data)
    path = File.join(@dir, "t-#{SecureRandom.hex(3)}.json")
    File.write(path, data.is_a?(String) ? data : data.to_json)
    path
  end

  test "the repo's carty theme loads and applies cleanly" do
    theme = StoreTheme.load("carty")
    assert_equal %w[colors layout theme typography], theme.keys.sort
    StoreTheme.apply!(@org, theme)
    assert_equal theme["colors"], @org.reload.effective_storefront_config["colors"]
  end

  test "apply then export round-trips, and only theme keys are touched" do
    @org.update_columns(storefront_config: { "tagline" => "Keep me", "contact" => { "email" => "a@b.example" } })
    StoreTheme.apply!(@org, { "colors" => { "primary" => "#112233" }, "typography" => { "font_family" => "Outfit" } })
    eff = @org.reload.effective_storefront_config
    assert_equal "#112233", eff.dig("colors", "primary")
    assert_equal "Keep me", eff["tagline"]
    assert_equal "a@b.example", eff.dig("contact", "email")
    assert_equal "#112233", StoreTheme.export(@org).dig("colors", "primary")
  end

  test "rejects files with unknown keys, unknown layout keys, invalid JSON or no file" do
    assert_raises(StoreTheme::InvalidTheme) { StoreTheme.load(theme_file({ "colors" => {}, "store_name" => "x" })) }
    assert_raises(StoreTheme::InvalidTheme) { StoreTheme.load(theme_file({ "layout" => { "hero_video" => true } })) }
    assert_raises(StoreTheme::InvalidTheme) { StoreTheme.load(theme_file("{ not json")) }
    assert_raises(StoreTheme::InvalidTheme) { StoreTheme.load(theme_file("[1,2]")) }
    assert_raises(StoreTheme::InvalidTheme) { StoreTheme.load("no-such-theme-#{SecureRandom.hex(3)}") }
  end

  test "an invalid colour or CSS injection is rejected and the store is unchanged" do
    before = @org.effective_storefront_config["colors"]
    error = assert_raises(ActiveRecord::RecordInvalid) do
      StoreTheme.apply!(@org, { "colors" => { "primary" => "red; background: url(http://attacker.example/leak)" } })
    end
    assert_match(/colors\.primary must be a valid hex color code/, error.message)
    assert_equal before, @org.reload.effective_storefront_config["colors"]
  end

  test "a disallowed font or theme name is rejected" do
    assert_raises(ActiveRecord::RecordInvalid) { StoreTheme.apply!(@org, { "typography" => { "font_family" => "Comic Sans MS" } }) }
    assert_raises(ActiveRecord::RecordInvalid) { StoreTheme.apply!(@org.reload, { "theme" => "unsafe_unknown_theme" }) }
  end
end
