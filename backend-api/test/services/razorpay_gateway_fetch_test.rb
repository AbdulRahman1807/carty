# test/services/razorpay_gateway_fetch_test.rb
# frozen_string_literal: true

require "test_helper"

class RazorpayGatewayFetchTest < ActiveSupport::TestCase
  setup do
    @gateway = RazorpayGateway.new(
      key_id: "rzp_test_fakekey",
      key_secret: "fakesecret",
      webhook_secret: "fakewebhook"
    )
  end

  test "fetch_refund validates presence of refund_id" do
    assert_raises(RazorpayGateway::GatewayError) do
      @gateway.fetch_refund("")
    end
  end

  def http_response(code, body)
    OpenStruct.new(code: code, body: body.to_json)
  end

  test "fetch_refund parses the Razorpay refund entity" do
    refund = { "id" => "rfnd_123", "entity" => "refund", "payment_id" => "pay_1", "amount" => 100, "currency" => "INR", "status" => "processed" }
    HTTParty.stub(:get, ->(url, **) { assert_equal "https://api.razorpay.com/v1/refunds/rfnd_123", url; http_response(200, refund) }) do
      result = @gateway.fetch_refund("rfnd_123")
      assert_equal "rfnd_123", result.id
      assert_equal "processed", result.status
      assert_equal "INR", result.currency
    end
  end

  test "fetch_all_payment_refunds validates presence of payment_id" do
    assert_raises(RazorpayGateway::GatewayError) do
      @gateway.fetch_all_payment_refunds(payment_id: "")
    end
  end

  test "fetch_all_payment_refunds pages through results and de-duplicates" do
    first_page = Array.new(2) { |i| { "id" => "rfnd_#{i}", "amount" => 100 } }
    second_page = [{ "id" => "rfnd_1", "amount" => 100 }, { "id" => "rfnd_9", "amount" => 50 }] # rfnd_1 repeats across pages
    urls = []
    pages = [first_page, second_page]
    HTTParty.stub(:get, ->(url, **) { urls << url; http_response(200, { "entity" => "collection", "items" => pages.shift || [] }) }) do
      result = @gateway.fetch_all_payment_refunds(payment_id: "pay_test_123", limit: 2, max_pages: 5)
      assert_kind_of RazorpayGateway::PaginationResult, result
      assert result.complete?
      assert_not result.safety_cap_reached?
      assert_equal(%w[rfnd_0 rfnd_1 rfnd_9], result.items.pluck("id"))
      assert_equal 3, result.item_count
      assert_equal 3, result.page_count, "a full page means there may be more, so a third (empty) page is read"
    end
    assert_match(/payments\/pay_test_123\/refunds\?count=2&skip=0&to=\d+/, urls[0])
    assert_match(/skip=2/, urls[1])
  end

  test "fetch_all_payment_refunds raises on a gateway error" do
    HTTParty.stub(:get, ->(*, **) { http_response(401, { "error" => { "description" => "Authentication failed" } }) }) do
      assert_raises(RazorpayGateway::ClientError) { @gateway.fetch_all_payment_refunds(payment_id: "pay_1") }
    end
  end

  test "PaginationResult helper methods behave correctly" do
    res_complete = RazorpayGateway::PaginationResult.new(
      items: [{ "id" => "rfnd_1" }],
      complete: true,
      item_count: 1,
      page_count: 1,
      safety_cap_reached: false,
      failure_reason: nil
    )
    assert res_complete.complete?
    assert_not res_complete.safety_cap_reached?

    res_capped = RazorpayGateway::PaginationResult.new(
      items: Array.new(500) { |i| { "id" => "rfnd_#{i}" } },
      complete: false,
      item_count: 500,
      page_count: 5,
      safety_cap_reached: true,
      failure_reason: :max_page_cap_reached
    )
    assert_not res_capped.complete?
    assert res_capped.safety_cap_reached?
    assert_equal :max_page_cap_reached, res_capped.failure_reason
  end
end
