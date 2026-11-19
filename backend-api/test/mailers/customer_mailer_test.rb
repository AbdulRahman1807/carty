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
        address_line_1: "123 Commerce St",
        city: "Mumbai",
        state: "Maharashtra",
        postal_code: "400001",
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
    @payment.update_columns( # a declined payment attempt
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

  # ---- Store identity (A1): emails speak for the client's store, never the platform ----

  def all_bodies(mail)
    [mail.html_part&.body&.decoded, mail.text_part&.body&.decoded, mail.body.decoded].compact.join("\n")
  end

  def every_customer_email
    refund_op = @payment.refund_operations.create!(amount: 10, currency: "INR", status: "processed", idempotency_key: "k-#{SecureRandom.hex(4)}", reason: "test")
    [
      CustomerMailer.order_confirmation(@order),
      CustomerMailer.payment_failed(@order, @payment),
      CustomerMailer.payment_requires_review(@order, @payment),
      CustomerMailer.refund_processed(@order, @payment, refund_op),
      CustomerMailer.email_verification(@user, "token123"),
    ]
  end

  test "customer emails use the store's support email, URL and name, never the platform's" do
    @org.update_columns(name: "Acme Threads", storefront_config: (@org.storefront_config || {}).deep_merge("contact" => { "email" => "help@acme-threads.example" }))
    @order.reload
    every_customer_email.each do |mail|
      body = all_bodies(mail)
      assert_not_includes body, "cartyshop", "#{mail.subject}: platform domain leaked"
      assert_not_includes body, "Carty", "#{mail.subject}: platform name leaked"
      assert_equal ["help@acme-threads.example"], mail.reply_to, mail.subject
      assert_match "Acme Threads", mail.subject
    end
    failed = all_bodies(CustomerMailer.payment_failed(@order, @payment))
    assert_includes failed, "mailto:help@acme-threads.example"
    assert_includes failed, "#{Rails.configuration.client_url}/checkout"
  end

  test "without a store support email the contact line is omitted rather than invented" do
    @org.update_columns(storefront_config: {})
    @order.reload
    mail = CustomerMailer.order_confirmation(@order)
    assert_nil mail.reply_to
    assert_not_includes all_bodies(mail), "mailto:"
  end

  test "sender is MAILER_SENDER shown with the store's name" do
    original = ENV["MAILER_SENDER"]
    ENV["MAILER_SENDER"] = "orders@acme-threads.example"
    @org.update_columns(name: "Acme Threads")
    Organization.stub(:current_store, @org.reload) do
      mail = CustomerMailer.order_confirmation(@order)
      assert_equal ["orders@acme-threads.example"], mail.from
      assert_includes mail[:from].to_s, "Acme Threads"
    end
  ensure
    ENV["MAILER_SENDER"] = original
  end
end
