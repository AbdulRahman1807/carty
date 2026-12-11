# frozen_string_literal: true

require "test_helper"

# A customer may cancel an order until it ships (Refund Policy, Terms): a paid online order is
# refunded automatically. A guest does it from the receipt with the order's guest token.
class CustomerCancellationTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
  end

  def paid_online_order(user:, status:)
    order = Order.create!(user: user, organization: @store,
                          shipping_address: { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210",
                                              address: "12 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: @variant.product.name,
                              price: 500, quantity: 2, total: 1000)
    order.update_columns(status: status, payment_status: "paid", subtotal: 1000, total: 1050, shipping_fee: 50)
    order.payments.create!(provider: "razorpay", payment_reference: "order_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_#{SecureRandom.hex(4)}", amount: 1050, currency: "INR", status: "completed")
    order
  end

  test "a customer cancels their paid online order before it ships, and it is refunded" do
    %w[confirmed processing].each do |status|
      order = paid_online_order(user: @customer, status: status)

      assert_enqueued_with(job: CancellationRefundJob) do
        patch cancel_api_v1_order_url(order), params: { reason: "Changed my mind" }, headers: auth_headers_for(@customer), as: :json
      end
      assert_response :success
      assert_equal "cancelled", order.reload.status, status
    end
  end

  test "a guest cancels their paid online order from the receipt with its token, and it is refunded" do
    order = paid_online_order(user: User.guest_checkout_for!(@store), status: "confirmed")
    token = order.raw_guest_token
    assert token.present?

    patch cancel_api_v1_order_url(order), params: { reason: "Changed my mind" }, as: :json
    assert_response :unauthorized

    assert_enqueued_with(job: CancellationRefundJob) do
      patch cancel_api_v1_order_url(order), params: { reason: "Changed my mind" }, headers: { "X-Guest-Order-Token" => token }, as: :json
    end
    assert_response :success
    assert_equal "cancelled", order.reload.status
  end

  test "a shipped order can't be cancelled by the customer" do
    order = paid_online_order(user: @customer, status: "shipped")

    patch cancel_api_v1_order_url(order), params: { reason: "Too late" }, headers: auth_headers_for(@customer), as: :json

    assert_response :unprocessable_entity
    assert_equal "shipped", order.reload.status
  end
end
