require "test_helper"

class StorefrontContentApiTest < ActionDispatch::IntegrationTest
  include TestImages

  setup do
    @store = organizations(:default)
    @staff_headers = auth_headers_for(users(:staff))
    @customer_headers = auth_headers_for(users(:customer))
    @tee = products(:tshirt)
  end

  def json_data
    response.parsed_body["data"]
  end

  # ------------------------------------------------------------------ public homepage

  test "the homepage payload has the live announcement, live banners and filled-in sections" do
    Announcement.create!(organization: @store, message: "Free shipping over ₹999", link_label: "Shop", link_url: "/products")
    live = Banner.new(organization: @store, title: "Monsoon edit", link_url: "/collections/monsoon", button_label: "Shop")
    live.image.attach(ImageUpload.normalize(generated_image_upload(1600, 600)))
    live.save!
    later = Banner.new(organization: @store, title: "Diwali", starts_at: 1.week.from_now)
    later.image.attach(ImageUpload.normalize(generated_image_upload(1600, 600)))
    later.save!
    picks = Collection.create!(name: "Picks", organization: @store)
    picks.replace_products!([@tee.id])
    empty = Collection.create!(name: "Empty", organization: @store)
    [
      { kind: "promo", title: "Monsoon sale", subtitle: "Up to 30% off rainwear", settings: { "button_label" => "Shop", "link_url" => "/collections/monsoon" } },
      { kind: "collection", title: "Our picks", settings: { "collection_id" => picks.id, "limit" => 4 } },
      { kind: "collection", title: "Nothing here", settings: { "collection_id" => empty.id } },
      { kind: "new_arrivals", title: "Hidden", is_active: false },
    ].each_with_index { |attrs, index| HomepageSection.create!(attrs.merge(organization: @store, position: index)) }

    get api_v1_storefront_home_url, as: :json
    assert_response :success
    assert_equal ["Monsoon edit"], json_data["banners"].pluck("title")
    assert_match(/ 1600w\z/, json_data.dig("banners", 0, "image", "srcset", "avif"))
    assert_equal %w[promo collection], json_data["sections"].pluck("kind"), "empty collections and hidden sections are left out"
    assert_equal [@tee.id], json_data.dig("sections", 1, "products").pluck("id")
    assert_equal "picks", json_data.dig("sections", 1, "collection", "slug")
  end

  test "the current announcement comes with the storefront config, on every page" do
    Announcement.create!(organization: @store, message: "Free shipping over ₹999", link_label: "Shop", link_url: "/products")

    get api_v1_storefront_config_url, as: :json
    assert_equal({ "id" => Announcement.last.id, "message" => "Free shipping over ₹999", "link_label" => "Shop", "link_url" => "/products" },
                 response.parsed_body.dig("data", "storefront_config", "announcement"))
  end

  test "a draft store's homepage and collections are closed to the public but open to the team" do
    @store.update!(status: "draft")
    preview = { "X-Preview-Store-Slug" => @store.slug }

    get api_v1_storefront_home_url, headers: @customer_headers.merge(preview), as: :json
    assert_includes [403, 404], response.status
    get api_v1_storefront_home_url, headers: @staff_headers.merge(preview), as: :json
    assert_response :success
  end

  # ------------------------------------------------------------------ public collections

  test "shoppers see active collections and their active products, page by page" do
    picks = Collection.create!(name: "Picks", organization: @store)
    picks.replace_products!([@tee.id])
    Collection.create!(name: "Secret", organization: @store, is_active: false)

    get api_v1_collections_url, as: :json
    assert_equal ["Picks"], json_data["data"].pluck("name")
    assert_nil json_data.dig("data", 0, "rules"), "the rules stay in the admin"

    get api_v1_collection_url("picks", per_page: 1)
    assert_response :success
    assert_equal [@tee.id], json_data["data"].pluck("id")
    assert_equal 1, json_data.dig("meta", "total_count")

    get api_v1_collection_url("secret"), as: :json
    assert_response :not_found
  end

  # ------------------------------------------------------------------ admin

  test "staff build a manual collection; the activity log records what changed" do
    post api_v1_admin_collections_url, headers: @staff_headers, as: :json,
                                       params: { collection: { name: "Staff picks", kind: "manual", product_ids: [@tee.id] } }
    assert_response :created
    id = json_data["id"]
    assert_equal [@tee.id], json_data["products"].pluck("id")
    assert_equal 1, json_data["product_count"]

    patch api_v1_admin_collection_url(id), headers: @staff_headers, as: :json,
                                           params: { collection: { name: "Weekend picks", product_ids: [] } }
    assert_response :success

    updated = ActivityEvent.where(action: "collection.updated").last
    assert_equal({ "from" => "Staff picks", "to" => "Weekend picks" }, updated.changes_made["name"])
    assert_equal ["Classic Tee"], updated.metadata["products_removed"]
    assert_equal "staff", updated.actor_role
  end

  test "rules can be previewed before saving, and invalid rules are explained" do
    post preview_api_v1_admin_collections_url, headers: @staff_headers, as: :json,
                                               params: { collection: { rules: { category_ids: [categories(:clothing).id] }, sort_order: "newest" } }
    assert_response :success
    assert_equal 1, json_data["count"]

    post preview_api_v1_admin_collections_url, headers: @staff_headers, as: :json,
                                               params: { collection: { rules: { min_price: "900", max_price: "100" } } }
    assert_response :unprocessable_entity
    assert_match "minimum price above the maximum", response.parsed_body["error"]
  end

  test "a collection on the homepage can't be deleted until its section is removed" do
    collection = Collection.create!(name: "Featured", organization: @store)
    HomepageSection.create!(organization: @store, kind: "collection", settings: { "collection_id" => collection.id })

    delete api_v1_admin_collection_url(collection), headers: @staff_headers, as: :json
    assert_response :unprocessable_entity
    assert Collection.exists?(collection.id)
  end

  test "banners are uploaded with their images, scheduled and reordered" do
    post api_v1_admin_banners_url, headers: @staff_headers, params: {
      banner: { title: "First", image: generated_image_upload(1800, 700), starts_at: 1.day.from_now.iso8601 },
    }
    assert_response :created
    assert_equal "scheduled", json_data["status"]
    first = json_data["id"]

    post api_v1_admin_banners_url, headers: @staff_headers, params: { banner: { title: "Second", image: generated_image_upload(400, 200) } }
    assert_response :unprocessable_entity
    assert_match "at least 640 pixels", response.parsed_body["error"]

    post api_v1_admin_banners_url, headers: @staff_headers, params: { banner: { title: "Second", image: generated_image_upload(1800, 700) } }
    second = json_data["id"]

    put reorder_api_v1_admin_banners_url, headers: @staff_headers, as: :json, params: { ids: [second, first] }
    assert_response :success
    assert_equal [second, first], json_data["data"].pluck("id")
  end

  test "the homepage is saved as one ordered list, all or nothing" do
    get api_v1_admin_homepage_url, headers: @staff_headers, as: :json
    assert json_data["is_default"]

    sections = [
      { kind: "features", settings: { items: [{ icon: "truck", title: "Ships in 24 hours", text: "From our Pune studio" }] } },
      { kind: "new_arrivals", title: "Just in", settings: { limit: 4 } },
    ]
    put api_v1_admin_homepage_url, headers: @staff_headers, as: :json, params: { sections: sections }
    assert_response :success
    assert_not json_data["is_default"]
    assert_equal %w[features new_arrivals], HomepageSection.where(org_id: @store.id).ordered.pluck(:kind)
    assert_equal "homepage.updated", ActivityEvent.last.action

    put api_v1_admin_homepage_url, headers: @staff_headers, as: :json,
                                   params: { sections: [{ kind: "categories" }, { kind: "promo" }] }
    assert_response :unprocessable_entity
    assert_match "Section 2", response.parsed_body["error"]
    assert_equal %w[features new_arrivals], HomepageSection.where(org_id: @store.id).ordered.pluck(:kind), "nothing changed"
  end

  test "customers can't edit any of it" do
    [
      [:get, api_v1_admin_collections_url],
      [:post, api_v1_admin_announcements_url, { announcement: { message: "Hacked" } }],
      [:put, api_v1_admin_homepage_url, { sections: [] }],
      [:get, api_v1_admin_banners_url],
    ].each do |verb, url, params|
      send(verb, url, headers: @customer_headers, params: params, as: :json)
      assert_response :forbidden, "#{verb.upcase} #{url}"
    end
    assert_not Announcement.exists?(message: "Hacked")
  end

  test "content changes are listed under the Content filter of the activity log" do
    post api_v1_admin_announcements_url, headers: @staff_headers, as: :json, params: { announcement: { message: "New season" } }
    assert_response :created

    get api_v1_admin_activity_events_url(category: "content"), headers: auth_headers_for(users(:admin)), as: :json
    assert_equal ["announcement.created"], json_data["data"].pluck("action")
  end
end
