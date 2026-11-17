require "test_helper"

class StorefrontContentTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
  end

  test "store links must be a path on this store or an https address" do
    good = ["/collections/summer-sale", "/products?category=1", "https://instagram.com/acme"]
    bad = ["//evil.example/x", "javascript:alert(1)", "http://insecure.example", "data:text/html,hi", "https://", "/a b", "collections/sale"]

    good.each { |link| assert StorefrontLinkValidator.valid_link?(link), link }
    bad.each { |link| assert_not StorefrontLinkValidator.valid_link?(link), link }
  end

  test "scheduled content is live only between its start and end, and only when switched on" do
    now = Time.current
    live = Announcement.create!(organization: @store, message: "Live")
    upcoming = Announcement.create!(organization: @store, message: "Soon", starts_at: now + 1.day)
    over = Announcement.create!(organization: @store, message: "Over", starts_at: now - 3.days, ends_at: now - 1.day)
    off = Announcement.create!(organization: @store, message: "Off", is_active: false)

    assert_equal [live], Announcement.live(now).to_a
    statuses = [live, upcoming, over, off].map { |a| a.schedule_status(now) }
    assert_equal %w[live scheduled ended off], statuses
    assert_not Announcement.new(organization: @store, message: "Bad", starts_at: now, ends_at: now - 1.hour).valid?
  end

  test "a scheduled announcement wins over an always-on one while it runs" do
    Announcement.create!(organization: @store, message: "Always on")
    sale = Announcement.create!(organization: @store, message: "Diwali sale", starts_at: 1.hour.ago, ends_at: 2.days.from_now)

    assert_equal sale, Announcement.current(@store.id)
    assert_equal "Always on", Announcement.current(@store.id, 3.days.from_now).message
  end

  test "a link label needs a link, and links are checked" do
    assert_not Announcement.new(organization: @store, message: "Hi", link_label: "Shop").valid?
    assert_not Announcement.new(organization: @store, message: "Hi", link_label: "Shop", link_url: "javascript:alert(1)").valid?
    assert Announcement.new(organization: @store, message: "Hi", link_label: "Shop", link_url: "/products").valid?
  end

  test "a banner needs an image, and a button needs a link" do
    banner = Banner.new(organization: @store, title: "Monsoon edit", button_label: "Shop now")
    assert_not banner.valid?
    assert_includes banner.errors[:image], "is required"
    assert_includes banner.errors[:link_url], "is needed for the button"
  end

  test "homepage sections check their settings for their kind" do
    collection = Collection.create!(name: "Picks", organization: @store)
    section = ->(attrs) { HomepageSection.new({ organization: @store }.merge(attrs)) }

    assert section.(kind: "collection", settings: { "collection_id" => collection.id, "limit" => 8 }).valid?
    assert_not section.(kind: "collection", settings: { "collection_id" => 0 }).valid?
    assert_not section.(kind: "new_arrivals", settings: { "limit" => 40 }).valid?
    assert section.(kind: "features", settings: { "items" => [{ "icon" => "truck", "title" => "Fast dispatch", "text" => "Ships in 24 hours" }] }).valid?
    assert_not section.(kind: "features", settings: { "items" => [{ "icon" => "rocket", "title" => "Fast" }] }).valid?
    assert_not section.(kind: "features", settings: { "items" => Array.new(5) { { "icon" => "truck", "title" => "x" } } }).valid?
    assert_not section.(kind: "promo", title: nil).valid?
    assert_not section.(kind: "promo", title: "Sale", settings: { "button_label" => "Shop", "link_url" => "//evil.example" }).valid?
    assert_not section.(kind: "newsletter").valid?
  end

  test "a store without saved sections gets the default homepage, with no made-up claims" do
    sections = HomepageSection.for_store(@store.id)

    assert_equal %w[categories new_arrivals], sections.map(&:kind)
    assert sections.none?(&:persisted?)
  end
end
