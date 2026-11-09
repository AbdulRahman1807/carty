require "test_helper"

class CustomerMailerTest < ActionMailer::TestCase
  setup do
    @user = users(:customer)
    @org = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)

    @order = Order.new(
      user: @user,
      organization: @org,
      status: "confirmed",
      payment_status: "paid",
      shipping_address: {
        name: "Jane Doe",
        email: "jane.doe@example.com",
        address_line1: "123 Commerce St",
        city: "Mumbai",
        state: "Maharashtra",
        postal_code: "400001"
      }.to_json,
      subtotal: @variant.price * 2,
      total: @variant.price * 2
    )

    @order.order_items.build(
      product_id: @product.id,
      product_variant_id: @variant.id,
      product_name: @product.name,
      price: @variant.price,
      quantity: 2,
      total: @variant.price * 2
    )
    @order.save!

    @payment = Payment.create!(
      order: @order,
      amount: @order.total,
      currency: "INR",
      status: "completed",
      payment_reference: "order_rzp_mock_123",
      gateway_payment_id: "pay_rzp_mock_456"
    )
  end

  test "order_confirmation renders subject, recipient, item details, and verified payment" do
    email = CustomerMailer.order_confirmation(@order)

    assert_emails 1 do
      email.deliver_now
    end

    assert_equal ["jane.doe@example.com"], email.to
    assert_includes email.subject, "Order Confirmed: ##{@order.order_number}"
    assert_includes email.html_part.body.to_s, "Jane Doe"
    assert_includes email.html_part.body.to_s, @order.order_number
    assert_includes email.html_part.body.to_s, "pay_rzp_mock_456"
    assert_includes email.html_part.body.to_s, @product.name
    assert_includes email.text_part.body.to_s, @order.order_number
  end

  test "payment_failed renders retry guidance and reservation countdown" do
    @order.update_columns(status: "pending", payment_status: "unpaid", expires_at: 20.minutes.from_now)
    @payment.update!(
      status: "failed",
      gateway_response: { "error" => { "description" => "Card declined by issuing bank" } }
    )

    email = CustomerMailer.payment_failed(@order, @payment)

    assert_emails 1 do
      email.deliver_now
    end

    assert_equal ["jane.doe@example.com"], email.to
    assert_includes email.subject, "Payment Action Needed: Order ##{@order.order_number}"
    assert_includes email.html_part.body.to_s, "Card declined by issuing bank"
    assert_includes email.html_part.body.to_s, "reserved"
    assert_includes email.html_part.body.to_s, "Retry Payment Now"
  end

  test "payment_requires_review clearly informs customer that payment is under investigation" do
    @order.update!(status: "payment_requires_review", payment_status: "paid")

    email = CustomerMailer.payment_requires_review(@order, @payment)

    assert_emails 1 do
      email.deliver_now
    end

    assert_equal ["jane.doe@example.com"], email.to
    assert_includes email.subject, "Payment Received - Under Review: Order ##{@order.order_number}"
    # Must NOT claim the order is confirmed!
    assert_not_includes email.subject, "Order Confirmed"
    assert_includes email.html_part.body.to_s, "Under Review"
    assert_includes email.html_part.body.to_s, "verifying stock availability"
    assert_includes email.html_part.body.to_s, "update by email regarding fulfillment or refund resolution"
  end

  test "refund_processed renders refund amount, refund ID, and bank timeline" do
    refund_op = @payment.refund_operations.create!(
      amount: @payment.amount,
      currency: "INR",
      status: "processed",
      idempotency_key: "rfnd_test_mail_1",
      gateway_refund_id: "rfnd_rzp_mock_789"
    )

    email = CustomerMailer.refund_processed(@order, @payment, refund_op)

    assert_emails 1 do
      email.deliver_now
    end

    assert_equal ["jane.doe@example.com"], email.to
    assert_includes email.subject, "Refund Processed: Order ##{@order.order_number}"
    assert_includes email.html_part.body.to_s, "rfnd_rzp_mock_789"
    assert_includes email.html_part.body.to_s, "5 to 7 business days"
  end
end
