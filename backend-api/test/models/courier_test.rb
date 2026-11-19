# frozen_string_literal: true

require "test_helper"

class CourierTest < ActiveSupport::TestCase
  test "every listed courier has a name and a tracking link or page" do
    assert Courier.list.any?
    Courier.list.each do |courier|
      assert courier.name.present?
      assert courier.tracking_url.present? || courier.tracking_page.present?, "#{courier.code} has nowhere to track"
      assert_match %r{\Ahttps://}, courier.tracking_url || courier.tracking_page
      assert_includes courier.tracking_url, "%{tracking_number}" if courier.tracking_url
    end
    assert_equal Courier.list.size, Courier.list.map(&:code).uniq.size
  end

  test "couriers are found by name or code, ignoring case, spaces and punctuation" do
    assert_equal "Blue Dart", Courier.named("bluedart").name
    assert_equal "Blue Dart", Courier.named(" BLUE-DART ").name
    assert_equal "India Post", Courier.named("india_post").name
    assert_nil Courier.named("Pigeon Express")
    assert_nil Courier.named("")
  end

  test "the tracking link goes to the shipment, or to the courier's tracking page" do
    assert_equal "https://www.xpressbees.com/shipment/tracking?awbNo=XB%20123", Courier.named("Xpressbees").link_for(" XB 123 ")
    assert_equal "https://www.dtdc.com/track-your-shipment/", Courier.named("DTDC").link_for("D123456")
  end

  test "shipping with a courier that isn't listed keeps the name and link as typed" do
    order = Order.create!(user: users(:customer), organization: organizations(:default), shipping_address: { email: "a@example.com" }.to_json)
    order.update_columns(status: "confirmed", payment_status: "paid")

    OrderFulfillmentService.ship!(order, carrier_name: "Local Rider", tracking_number: "LR-0001", actor: users(:staff))
    assert_equal ["Local Rider", nil], [order.reload.carrier_name, order.tracking_url]
  end
end
