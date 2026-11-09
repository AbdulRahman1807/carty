require "test_helper"

class LaunchChecklistTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @store.update_columns(status: "published", storefront_config: {
      "contact" => { "email" => "help@store.example", "address" => "1 MG Road, Bengaluru" },
      "legal" => { "legal_entity_name" => "Store Pvt Ltd", "entity_structure" => "sole_proprietorship",
                   "grievance_officer" => { "name" => "Asha" }, },
    })
    @store.reload
  end

  def status_of(items, key) = items.find { |i| i.key == key }&.status

  test "a configured store is ready; test-mode payments and no webhook yet are warnings" do
    items = LaunchChecklist.for(@store)
    assert LaunchChecklist.ready?(items), items.select { |i| i.status == "fail" }.map(&:to_h).inspect
    assert_equal "ok", status_of(items, "legal")
    assert_equal "ok", status_of(items, "gst")
    assert_equal "ok", status_of(items, "support_email")
    assert_equal "warn", status_of(items, "payments"), "fake gateway uses test keys"
    assert_equal "ok", status_of(items, "webhook_secret")
    assert_equal "warn", status_of(items, "webhook_delivery")
    assert_equal "ok", status_of(items, "products")
  end

  test "missing GST registration, demo GSTIN, missing payments keys and no support email fail" do
    @store.update_columns(business_settings: {}, storefront_config: { "legal" => { "gstin" => GstCalculator::DEMO_GSTINS.first } })
    ENV.delete("RAZORPAY_KEY_ID")
    ENV.delete("RAZORPAY_WEBHOOK_SECRET")
    items = LaunchChecklist.for(@store.reload)
    assert_not LaunchChecklist.ready?(items)
    %w[legal gst support_email payments webhook_secret].each { |key| assert_equal "fail", status_of(items, key), key }

    @store.update_columns(storefront_config: {})
    assert_match(/No GST state or GSTIN/, LaunchChecklist.for(@store.reload).find { |i| i.key == "gst" }.detail)
  end

  test "no product in stock fails; draft store warns; owner email is checked when a user is given" do
    ProductVariant.update_all(stock: 0)
    @store.update_columns(status: "draft")
    items = LaunchChecklist.for(@store.reload, user: users(:admin))
    assert_equal "fail", status_of(items, "products")
    assert_equal "warn", status_of(items, "status")
    assert_includes items.map(&:key), "owner_email"
  end
end

class LaunchChecklistEndpointTest < ActionDispatch::IntegrationTest
  test "admins get the checklist; customers are refused" do
    get "/api/v1/admin/launch_checklist", headers: auth_headers_for(users(:admin))
    assert_response :success
    data = response.parsed_body["data"]
    assert_includes [true, false], data["ready"]
    assert(data["items"].all? { |i| %w[key label status detail].all? { |k| i.key?(k) } })
    assert_not_includes response.body, FakeRazorpayGateway::KEY_SECRET

    get "/api/v1/admin/launch_checklist", headers: auth_headers_for(users(:customer))
    assert_response :forbidden
  end
end
