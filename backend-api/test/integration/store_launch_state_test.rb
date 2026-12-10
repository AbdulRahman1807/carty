require "test_helper"

# A store is created as a draft, opens only when published, and shows the public nothing but its
# branding until then. No stock marketing copy is filled in for a new store.
class StoreLaunchStateTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
  end

  test "a store created for a new deployment starts as a draft" do
    with_env("STORE_SLUG" => "fresh-store") do
      store = Organization.provision!
      assert_equal "fresh-store", store.slug
      assert store.draft?, "a new store must not be open to the public before it is published"
    end
  end

  test "reading the store never creates one" do
    with_env("STORE_SLUG" => "missing-store") do
      assert_no_difference("Organization.count") do
        assert_raises(Organization::StoreNotProvisioned) { Organization.current_store }
      end
    end
  end

  test "the status column defaults to draft" do
    assert_equal "draft", Organization.new.status
  end

  # Requests as the storefront makes them: no store headers (this deployment has one store).
  test "a draft store shows the public only its branding" do
    @store.update!(status: "draft")

    get api_v1_storefront_config_url, as: :json
    assert_response :forbidden
    body = response.parsed_body
    assert_match(/draft mode/i, body["error"])
    assert_equal "draft", body.dig("data", "organization", "status")
    config = body.dig("data", "storefront_config")
    assert_equal "Carty", config["store_name"]
    assert_equal %w[apple_touch_icon_url colors favicon_url logo logo_url site_url status store_name tagline theme typography],
                 config.keys.sort, "nothing about the catalogue, policies, contacts or settings"
  end

  test "a draft store's catalogue isn't reachable through the chat assistant or product reviews" do
    @store.update!(status: "draft")

    post api_v1_chat_url, params: { message: "warm hats" }, as: :json
    assert_response :forbidden
    assert_equal "Store is currently in draft mode and not open to the public", response.parsed_body["error"]

    get api_v1_product_reviews_url(products(:tshirt)), as: :json
    assert_response :forbidden
  end

  test "the store team sees a draft store's full settings" do
    @store.update!(status: "draft")

    signed_in = { "Authorization" => auth_headers_for(users(:staff))["Authorization"] }
    get api_v1_storefront_config_url, headers: signed_in, as: :json
    assert_response :success
    assert_equal "draft", response.parsed_body.dig("data", "organization", "status")
    assert response.parsed_body.dig("data", "storefront_config").key?("policies")
  end

  test "a new store has no stock description" do
    store = Organization.create!(name: "Fresh Store", slug: "fresh-store-2")

    assert_equal "", store.effective_storefront_config["description"]
    assert_nil store.effective_storefront_config.dig("footer", "about_text")
  end

  private

  def with_env(values)
    previous = values.keys.index_with { |key| ENV[key] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| ENV[key] = value }
  end
end
