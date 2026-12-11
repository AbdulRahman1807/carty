# frozen_string_literal: true

require "test_helper"

# A guest returns items from their order page, the same way they view and cancel the order: with
# the order's guest token (from checkout, or from the order lookup the delivered email links to).
class GuestReturnsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @variant = product_variants(:tshirt_medium)
    @guest_user = User.guest_checkout_for!(@store)
    @order = Order.create!(user: @guest_user, organization: @store,
                           shipping_address: { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210",
                                               address: "12 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }.to_json)
    @order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: @variant.product.name,
                               price: 500, quantity: 2, total: 1000)
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago, payment_status: "paid", subtotal: 1000, total: 1000)
    @token = @order.raw_guest_token
  end

  def request_return(headers: {})
    post return_request_api_v1_order_url(@order), params: { reason: "Too small" }, headers: headers, as: :json
  end

  test "a guest with the order's token requests a return, recorded against the order's customer" do
    assert_difference -> { OrderReturn.count }, 1 do
      request_return(headers: { "X-Guest-Order-Token" => @token })
    end

    assert_response :created
    order_return = OrderReturn.last
    assert_equal [@order.id, @guest_user.id, "requested"], [order_return.order_id, order_return.user_id, order_return.status]
    assert_equal "return_requested", @order.reload.status
  end

  test "the guest is emailed at their checkout address when the store approves the return" do
    request_return(headers: { "X-Guest-Order-Token" => @token })
    ActionMailer::Base.deliveries.clear

    perform_enqueued_jobs { OrderReturnService.approve!(order_return: OrderReturn.last, admin: users(:staff)) }

    approval = ActionMailer::Base.deliveries.find { |mail| mail.to == ["riya@example.com"] && mail.subject.match?(/approved/i) }
    assert approval, "sent: #{ActionMailer::Base.deliveries.map { |mail| [mail.to, mail.subject] }.inspect}"
  end

  test "a guest token from the order lookup works too" do
    request_return(headers: { "X-Guest-Order-Token" => @order.generate_token_for(:guest_lookup) })

    assert_response :created
  end

  test "the delivered email sends the guest to their order page, where the return is requested" do
    mail = CustomerMailer.order_delivered(@order)
    text = mail.text_part.body.decoded

    assert_includes text, "You can request a return until"
    assert_includes text, "from your order page: #{Rails.configuration.client_url}/track-order?order=#{@order.order_number}"
  end

  test "without the token, or with another's, nothing is requested" do
    assert_no_difference -> { OrderReturn.count } do
      request_return
      assert_response :unauthorized
      request_return(headers: { "X-Guest-Order-Token" => "wrong" })
      assert_response :unauthorized
      request_return(headers: auth_headers_for(users(:customer)))
      assert_response :forbidden
    end
  end
end
