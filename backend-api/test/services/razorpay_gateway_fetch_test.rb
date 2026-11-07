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

  test "fetch_refund returns mock object in test environment" do
    result = @gateway.fetch_refund("rfnd_mock_123")
    assert_equal "rfnd_mock_123", result.id
    assert_equal "processed", result.status
    assert_equal "INR", result.currency
  end

  test "fetch_all_payment_refunds validates presence of payment_id" do
    assert_raises(RazorpayGateway::GatewayError) do
      @gateway.fetch_all_payment_refunds(payment_id: "")
    end
  end

  test "fetch_all_payment_refunds returns typed PaginationResult in test environment" do
    result = @gateway.fetch_all_payment_refunds(payment_id: "pay_test_123")
    assert_kind_of RazorpayGateway::PaginationResult, result
    assert result.complete?
    assert_not result.safety_cap_reached?
    assert_equal 0, result.item_count
    assert_equal 1, result.page_count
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
