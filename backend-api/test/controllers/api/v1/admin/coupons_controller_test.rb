# frozen_string_literal: true

require "test_helper"

class Api::V1::Admin::CouponsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @store = organizations(:default)
    @owner = users(:admin)
    @headers = auth_headers_for(@owner)
  end

  def create_coupon(attributes = {}, headers: @headers)
    post api_v1_admin_coupons_url, params: { coupon: { code: "diwali10", discount_type: "percentage", discount_value: "10",
                                                       max_discount: "200", min_subtotal: "999", max_redemptions_per_user: 1, }.merge(attributes) },
                                   headers: headers, as: :json
  end

  def used_order(coupon)
    order = Order.create!(user: users(:customer), organization: @store, shipping_address: { email: "a@example.com" }.to_json, coupon: coupon, coupon_code: coupon.code)
    CouponRedemption.create!(coupon: coupon, order: order, user: users(:customer), discount_amount: 10, status: "confirmed")
    order
  end

  test "the owner creates a code, which is logged" do
    create_coupon

    assert_response :created
    data = response.parsed_body["data"]
    assert_equal ["DIWALI10", "percentage", "10.00", "200.00", "999.00", 0, "active"],
                 data.values_at("code", "discount_type", "discount_value", "max_discount", "min_subtotal", "uses", "state")
    event = ActivityEvent.order(:id).last
    assert_equal ["coupon.created", "Coupon DIWALI10"], [event.action, event.subject_label]
  end

  test "staff and customers can't see or change codes" do
    [users(:staff), users(:customer)].each do |user|
      get api_v1_admin_coupons_url, headers: auth_headers_for(user)
      assert_response :forbidden

      create_coupon({}, headers: auth_headers_for(user))
      assert_response :forbidden
    end
    assert_not Coupon.exists?(code: "DIWALI10")
  end

  test "the list shows each code's uses and what a shopper would find" do
    used = Coupon.create!(org_id: @store.id, code: "USED", discount_type: "fixed_amount", discount_value: 50, max_redemptions: 1)
    used_order(used)
    Coupon.create!(org_id: @store.id, code: "LATER", discount_type: "fixed_amount", discount_value: 50, starts_at: 1.day.from_now)
    Coupon.create!(org_id: @store.id, code: "OLD", discount_type: "fixed_amount", discount_value: 50, expires_at: 1.day.ago)
    Coupon.create!(org_id: @store.id, code: "PAUSED", discount_type: "fixed_amount", discount_value: 50, is_active: false)

    get api_v1_admin_coupons_url, headers: @headers

    assert_response :success
    states = response.parsed_body["data"].to_h { |c| [c["code"], [c["state"], c["uses"]]] }
    assert_equal({ "USED" => ["used_up", 1], "LATER" => ["scheduled", 0], "OLD" => ["expired", 0], "PAUSED" => ["off", 0] }, states)
  end

  test "invalid codes are refused with the reason" do
    create_coupon({ code: "SAVE 10%", discount_value: "150" })

    assert_response :unprocessable_entity
    message = response.parsed_body["error"]
    assert_includes message, "Code can only have letters, numbers, hyphens and underscores"
    assert_includes message, "Discount value percentage discount cannot exceed 100%"
  end

  test "switching a code off is logged with what changed" do
    coupon = Coupon.create!(org_id: @store.id, code: "PAUSE", discount_type: "fixed_amount", discount_value: 50)

    patch api_v1_admin_coupon_url(coupon), params: { coupon: { is_active: false } }, headers: @headers, as: :json

    assert_response :success
    assert_equal "off", response.parsed_body.dig("data", "state")
    assert_equal({ "is_active" => { "from" => true, "to" => false } }, ActivityEvent.order(:id).last.changes_made)
  end

  test "an unused code can be deleted; a used one must be switched off instead" do
    unused = Coupon.create!(org_id: @store.id, code: "UNUSED", discount_type: "fixed_amount", discount_value: 50)
    used = Coupon.create!(org_id: @store.id, code: "USED", discount_type: "fixed_amount", discount_value: 50)
    used_order(used)

    delete api_v1_admin_coupon_url(unused), headers: @headers
    assert_response :success
    assert_not Coupon.exists?(unused.id)
    assert_equal "coupon.deleted", ActivityEvent.order(:id).last.action

    delete api_v1_admin_coupon_url(used), headers: @headers
    assert_response :unprocessable_content
    assert_equal "This code has been used on orders. Switch it off instead.", response.parsed_body["error"]
    assert Coupon.exists?(used.id)
  end

  test "another store's codes can't be changed" do
    other_store = Organization.create!(name: "Other Store", slug: "other-store-admin-coupons")
    foreign = Coupon.create!(org_id: other_store.id, code: "FOREIGN", discount_type: "fixed_amount", discount_value: 50)

    patch api_v1_admin_coupon_url(foreign), params: { coupon: { is_active: false } }, headers: @headers, as: :json

    assert_response :not_found
    assert foreign.reload.is_active
  end
end
