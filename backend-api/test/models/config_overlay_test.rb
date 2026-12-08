# frozen_string_literal: true

require "test_helper"

class ConfigOverlayTest < ActiveSupport::TestCase
  DEFAULTS = { "name" => "Default", "colors" => { "primary" => "red", "accent" => "blue" }, "links" => ["a"], "count" => 3 }.freeze

  test "saved values replace defaults, hashes merging key by key" do
    result = ConfigOverlay.apply(DEFAULTS, "name" => "Saved", "colors" => { "primary" => "green" })

    assert_equal({ "name" => "Saved", "colors" => { "primary" => "green", "accent" => "blue" }, "links" => ["a"], "count" => 3 }, result)
  end

  test "a nil never replaces a default, at any depth" do
    result = ConfigOverlay.apply(DEFAULTS, "name" => nil, "colors" => { "accent" => nil })

    assert_equal "Default", result["name"]
    assert_equal "blue", result.dig("colors", "accent")
  end

  test "false, zero and empty values are values" do
    result = ConfigOverlay.apply(DEFAULTS, "name" => "", "count" => 0, "links" => [])

    assert_equal({ "name" => "", "count" => 0, "links" => [] }, result.slice("name", "count", "links"))
  end

  test "a list replaces the default list whole, and a hash can replace a value that was not one" do
    result = ConfigOverlay.apply(DEFAULTS, "links" => %w[b c], "count" => { "x" => 1 })

    assert_equal %w[b c], result["links"]
    assert_equal({ "x" => 1 }, result["count"])
  end

  test "keys the defaults do not have are kept" do
    assert_equal "kept", ConfigOverlay.apply(DEFAULTS, "extra" => "kept")["extra"]
  end

  test "saved values that are not a hash are ignored" do
    [nil, [1], "text", 5].each { |saved| assert_equal DEFAULTS, ConfigOverlay.apply(DEFAULTS, saved) }
  end

  test "the defaults are copied, never changed" do
    result = ConfigOverlay.apply(DEFAULTS, "colors" => { "primary" => "green" })
    result["colors"]["accent"] = "pink"
    result["links"] << "z"

    assert_equal({ "primary" => "red", "accent" => "blue" }, DEFAULTS["colors"])
    assert_equal ["a"], DEFAULTS["links"]
  end

  test "saved values are copied too, so changing the result never changes the saved document" do
    saved = { "links" => %w[b c], "colors" => { "primary" => "green" }, "count" => { "x" => [1] } }
    result = ConfigOverlay.apply(DEFAULTS, saved)
    result["links"] << "z"
    result["colors"]["primary"] = "pink"
    result["count"]["x"] << 2

    assert_equal({ "links" => %w[b c], "colors" => { "primary" => "green" }, "count" => { "x" => [1] } }, saved)
  end
end
