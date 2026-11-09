require "test_helper"

# A GST-registered store must have a known registration state before it can take orders: the
# state decides CGST+SGST vs IGST on every invoice and is never defaulted or guessed. The demo
# GSTIN shown in the admin UI must never count as a real registration outside development/test.
class GstRegistrationTest < ActionDispatch::IntegrationTest
  DEMO_GSTIN = GstCalculator::DEMO_GSTINS.first

  setup do
    @org = organizations(:default)
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @address = { full_name: "John Doe", email: "john@example.com", phone: "9876543210",
                 address: "123 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
  end

  def configure!(gst_state: nil, gstin: nil, exempt: false)
    config = (@org.storefront_config || {}).deep_dup
    config["legal"] = (config["legal"] || {}).merge("gstin" => gstin, "gst_exempt" => exempt)
    @org.update_columns(business_settings: (@org.business_settings || {}).merge("gst_state" => gst_state),
                        storefront_config: config)
    @org.reload
  end

  # Production behaviour for the demo GSTIN, without switching the whole app to production.
  def in_production(&)
    GstCalculator.stub(:demo_gstin_allowed?, false, &)
  end

  def place_order
    post api_v1_orders_url,
         params: { order: { shipping_address: @address }, items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }] },
         headers: auth_headers_for(@user), as: :json
  end

  test "registration status: nothing configured is missing, never a default state" do
    configure!
    assert_nil GstCalculator.seller_state(@org)
    assert_equal :missing, GstCalculator.registration_status(@org)
  end

  test "registration status: explicit gst_state, a real GSTIN, or exemption all count" do
    configure!(gst_state: "Karnataka")
    assert_equal :configured, GstCalculator.registration_status(@org)

    configure!(gstin: "29ABCDE1234F1Z5")
    assert_equal "Karnataka", GstCalculator.seller_state(@org)
    assert_equal :configured, GstCalculator.registration_status(@org)

    configure!(exempt: true)
    assert_equal :exempt, GstCalculator.registration_status(@org)
  end

  test "the demo GSTIN is ignored in production, so the store counts as unconfigured" do
    configure!(gstin: DEMO_GSTIN)
    assert_equal "Maharashtra", GstCalculator.seller_state(@org), "usable for local QA"

    in_production do
      assert_nil GstCalculator.seller_state(@org)
      assert_equal :missing, GstCalculator.registration_status(@org)
    end
  end

  test "the demo GSTIN cannot be saved in production" do
    config = (@org.storefront_config || {}).deep_dup
    config["legal"] = (config["legal"] || {}).merge("gstin" => DEMO_GSTIN)
    @org.business_settings = (@org.business_settings || {}).merge("gst_state" => nil)
    @org.storefront_config = config

    in_production do
      assert_not @org.valid?
      assert(@org.errors[:storefront_config].any? { |m| m.include?("example GSTIN") })
    end
  end

  test "gst_state must agree with the GSTIN's state" do
    @org.business_settings = (@org.business_settings || {}).merge("gst_state" => "Tamil Nadu")
    @org.storefront_config = (@org.storefront_config || {}).deep_merge("legal" => { "gstin" => "29ABCDE1234F1Z5" })
    assert_not @org.valid?
    assert(@org.errors[:business_settings].any? { |m| m.include?("does not match the state of the GSTIN") })
  end

  test "checkout refuses orders while the store's GST state is missing, without touching stock" do
    configure!
    stock = @variant.stock
    assert_no_difference -> { Order.count } do
      place_order
    end
    assert_response :unprocessable_entity
    assert_match "GST registration isn't set up", response.parsed_body["error"]
    assert_equal stock, @variant.reload.stock
  end

  test "checkout refuses orders in production when the only registration is the demo GSTIN" do
    configure!(gstin: DEMO_GSTIN)
    in_production do
      assert_no_difference -> { Order.count } do
        place_order
      end
    end
    assert_response :unprocessable_entity
    assert_match "GST registration isn't set up", response.parsed_body["error"]
  end

  test "checkout accepts orders from a GST-exempt store with no state" do
    configure!(exempt: true)
    place_order
    assert_response :created
  end

  test "checkout splits tax by the configured state" do
    configure!(gst_state: "Karnataka")
    place_order
    assert_response :created
    details = Order.order(:created_at).last.pricing_details
    details = JSON.parse(details) if details.is_a?(String)
    assert_equal "intra_state", details.dig("tax_details", "supply_type")
  end
end
