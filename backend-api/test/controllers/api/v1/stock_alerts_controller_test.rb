# frozen_string_literal: true

require "test_helper"

class Api::V1::StockAlertsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:customer)
    @headers = auth_headers_for(@user)
    @product = products(:tshirt)
    @sold_out = @product.variants.create!(name: "Sold out", sku: "TEE-SO", price: 29.99, stock: 0)
  end

  test "a signed-in customer can follow a sold-out size; asking twice keeps one alert" do
    post "/api/v1/stock_alerts", params: { product_variant_id: @sold_out.id }, as: :json
    assert_response :unauthorized

    2.times do
      post "/api/v1/stock_alerts", params: { product_variant_id: @sold_out.id }, headers: @headers, as: :json
      assert_response :success
    end
    assert_equal 1, @user.stock_alerts.open.count

    get "/api/v1/stock_alerts?product_id=#{@product.id}", headers: @headers, as: :json
    assert_equal [@sold_out.id], response.parsed_body["data"].pluck("product_variant_id")

    alert = @user.stock_alerts.sole
    delete "/api/v1/stock_alerts/#{alert.id}", headers: @headers, as: :json
    assert_response :success
    assert_empty @user.stock_alerts.reload
  end

  test "a size that is in stock, switched off or on an unlisted product can't be followed" do
    in_stock = product_variants(:tshirt_medium)
    off = @product.variants.create!(name: "Off", sku: "TEE-OFF", price: 29.99, stock: 0, is_active: false)

    [in_stock, off].each do |variant|
      post "/api/v1/stock_alerts", params: { product_variant_id: variant.id }, headers: @headers, as: :json
      assert_not response.successful?
    end
    assert_empty @user.stock_alerts
  end

  test "nobody sees or removes another customer's alerts" do
    other = User.create!(email_address: "other@example.com", password: "password123", role: "customer", organization: organizations(:default))
    alert = other.stock_alerts.create!(product: @product, product_variant: @sold_out)

    get "/api/v1/stock_alerts", headers: @headers, as: :json
    assert_empty response.parsed_body["data"]
    delete "/api/v1/stock_alerts/#{alert.id}", headers: @headers, as: :json
    assert StockAlert.exists?(alert.id)
  end

  test "there is a limit to how many sizes one customer follows" do
    StockAlert::MAX_OPEN_PER_USER.times do |i|
      variant = @product.variants.create!(name: "Size #{i}", sku: "TEE-L#{i}", price: 10, stock: 0)
      @user.stock_alerts.create!(product: @product, product_variant: variant)
    end

    post "/api/v1/stock_alerts", params: { product_variant_id: @sold_out.id }, headers: @headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "You can follow at most #{StockAlert::MAX_OPEN_PER_USER} items at a time", response.parsed_body["error"]
  end

  test "the messages about one item don't call it a size" do
    post "/api/v1/stock_alerts", params: { product_variant_id: 0 }, headers: @headers, as: :json
    assert_equal "Item not found", response.parsed_body["error"]

    alert = @user.stock_alerts.create!(product: @product, product_variant: @sold_out)
    delete "/api/v1/stock_alerts/#{alert.id}", headers: @headers, as: :json
    assert_equal "You won't be emailed about this item", response.parsed_body["message"]
  end
end
