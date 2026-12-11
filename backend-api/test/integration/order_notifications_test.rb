require "test_helper"

# Batch C: every order, return and staff email is triggered by the workflow that changes the
# state, sent once, to the right people, in the store's own name.
class OrderNotificationsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  setup do
    @store = organizations(:default)
    @store.update_columns(
      name: "Acme Threads",
      storefront_config: { "contact" => { "email" => "help@acme.example" },
                           "legal" => { "registered_address" => "5 Warehouse Rd, Bengaluru 560001" }, },
      business_settings: (@store.business_settings || {}).merge("order_notification_emails" => ["orders@acme.example", "owner@acme.example"])
    )
    @admin = users(:admin)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
    @order = paid_order
    ActionMailer::Base.deliveries.clear
  end

  # ---------------------------------------------------------------- helpers

  def paid_order(status: "confirmed")
    order = Order.create!(user: @customer, organization: @store,
                          shipping_address: { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210",
                                              address: "12 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: @variant.product.name,
                              price: 500, quantity: 2, total: 1000)
    order.update_columns(status: status, payment_status: "paid", subtotal: 1000, total: 1050, shipping_fee: 50, tax: 160.17,
                         invoice_number: "INV/26-27/#{SecureRandom.random_number(999_999).to_s.rjust(6, '0')}", invoiced_at: Time.current)
    order.payments.create!(provider: "razorpay", payment_reference: "order_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_#{SecureRandom.hex(4)}", amount: 1050, currency: "INR", status: "completed")
    order.reload
  end

  # Types of the NotificationJobs enqueued by the block, in order.
  def notifications_from
    before = enqueued_jobs.size
    yield
    enqueued_jobs[before..].select { |j| j["job_class"] == "NotificationJob" }.map { |j| j["arguments"].first }
  end

  def body_of(mail)
    [mail.html_part&.body&.decoded, mail.text_part&.body&.decoded].compact.join("\n")
  end

  def sent_mail(subject_fragment)
    perform_enqueued_jobs(only: NotificationJob)
    ActionMailer::Base.deliveries.find { |m| m.subject.include?(subject_fragment) } ||
      flunk("no email with #{subject_fragment.inspect}; sent: #{ActionMailer::Base.deliveries.map(&:subject).inspect}")
  end

  # ---------------------------------------------------------------- fulfilment

  test "shipping emails the customer once, with courier, tracking link and address" do
    types = notifications_from do
      OrderFulfillmentService.ship!(@order, carrier_name: "Delhivery", tracking_number: "DL123456789",
                                            tracking_url: "https://track.example/DL123456789", actor: @admin)
    end
    assert_equal ["order_shipped"], types

    mail = sent_mail("Order Shipped")
    assert_equal ["riya@example.com"], mail.to
    assert_equal ["help@acme.example"], mail.reply_to
    body = body_of(mail)
    %w[Delhivery DL123456789 https://track.example/DL123456789 12\ MG\ Road Acme\ Threads].each { |text| assert_includes body, text }

    # Re-submitting the same shipment is a no-op: no second email.
    assert_empty(notifications_from {
      OrderFulfillmentService.ship!(@order.reload, carrier_name: "Delhivery", tracking_number: "DL123456789", actor: @admin)
    })
  end

  test "delivery emails the customer with the return deadline" do
    @order.update_columns(status: "shipped", shipped_at: 2.days.ago, carrier_name: "Delhivery", tracking_number: "DL1234")
    assert_equal(["order_delivered"], notifications_from { OrderFulfillmentService.deliver!(@order, actor: @admin) })

    body = body_of(sent_mail("Order Delivered"))
    deadline = (@order.reload.delivered_at + @order.return_window).in_time_zone("Asia/Kolkata").strftime("%-d %B %Y")
    assert_includes body, deadline
  end

  # ---------------------------------------------------------------- cancellation

  test "store cancelling a paid order emails the customer, with the refund it will receive" do
    assert_includes notifications_from { OrderCancellationService.cancel!(@order, actor: @admin, reason: "internal: suspected fraud") },
                    "order_cancelled"

    body = body_of(sent_mail("Order Cancelled"))
    assert_includes body, "we've had to cancel"
    assert_includes body, "A refund of ₹1,050.00 is on its way"
    assert_not_includes body, "suspected fraud", "internal cancellation notes are never shown to the customer"
  end

  test "a customer cancelling their own paid order is told it was at their request" do
    OrderCancellationService.cancel!(@order, actor: @customer, reason: "changed my mind")
    assert_includes body_of(sent_mail("Order Cancelled")), "As you requested"
  end

  test "unpaid orders that are cancelled or expire send no cancellation email" do
    unpaid = Order.create!(user: @customer, organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    assert_not_includes notifications_from { OrderCancellationService.cancel!(unpaid, actor: @customer) }, "order_cancelled"

    expiring = Order.create!(user: @customer, organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    expiring.update_columns(expires_at: 1.minute.ago)
    assert_not_includes notifications_from { ExpireUnpaidOrdersJob.perform_now }, "order_cancelled"
  end

  # ---------------------------------------------------------------- returns

  test "the return lifecycle emails the customer at each step and alerts staff of the request" do
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago)

    order_return = nil
    types = notifications_from do
      order_return = OrderReturnService.request_return!(order: @order, user: @customer, reason: "Too small", notes: "customer note")
    end
    assert_equal %w[return_requested staff_return_requested], types
    perform_enqueued_jobs(only: NotificationJob)
    staff = ActionMailer::Base.deliveries.find { |m| m.subject.include?("Return requested") }
    assert_equal %w[orders@acme.example owner@acme.example], staff.to
    assert_equal ["riya@example.com"], staff.reply_to
    assert_includes body_of(ActionMailer::Base.deliveries.find { |m| m.subject.include?("Return Request Received") }), "Too small"

    assert_equal(["return_approved"], notifications_from { OrderReturnService.approve!(order_return: order_return, admin: @admin) })
    approved = body_of(sent_mail("Return Approved"))
    assert_includes approved, "5 Warehouse Rd, Bengaluru 560001"
    assert_includes approved, @order.order_number

    # The refund runs afterwards in ReturnRefundJob, so "return received" comes first and
    # "refund processed" follows once the refund completes.
    assert_equal(["return_received"],
                 notifications_from { OrderReturnService.receive_and_complete!(order_return: order_return.reload, admin: @admin) })
    assert_includes body_of(sent_mail("Return Received")), "is on its way"
    perform_enqueued_jobs(only: ReturnRefundJob)
    queued = enqueued_jobs.select { |j| j["job_class"] == "NotificationJob" }.map { |j| j["arguments"].first }
    assert_includes queued, "refund_processed"
  end

  test "a rejected return shows the rejection reason, and never other notes on the return" do
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: @order, user: @customer, reason: "Too small", notes: "INTERNAL-NOTE")
    perform_enqueued_jobs(only: NotificationJob)
    ActionMailer::Base.deliveries.clear

    OrderReturnService.reject!(order_return: order_return, admin: @admin)
    body = body_of(sent_mail("Return Request Update"))
    assert_not_includes body, "INTERNAL-NOTE"
    assert_not_includes body, "Reason:"
  end

  test "a rejection reason given by the store is shown" do
    @order.update_columns(status: "delivered", delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: @order, user: @customer, reason: "Too small")
    OrderReturnService.reject!(order_return: order_return, admin: @admin, reason: "Worn items can't be returned")
    assert_includes body_of(sent_mail("Return Request Update")), "Worn items can't be returned"
  end

  # ---------------------------------------------------------------- staff alerts from payments

  test "a confirmed payment emails the customer and alerts staff, replying to the customer" do
    pending = Order.create!(user: @customer, organization: @store,
                            shipping_address: { full_name: "Riya Sen", email: "riya@example.com" }.to_json)
    pending.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: 500, quantity: 1, total: 500)
    pending.update_columns(total: 500, subtotal: 500)
    payment = pending.payments.create!(provider: "razorpay", payment_reference: "order_x#{SecureRandom.hex(3)}", amount: 500, currency: "INR", status: "pending")

    types = notifications_from { Order.transaction { PaymentConfirmation.apply!(order: pending, payment: payment, gateway_payment_id: "pay_new1") } }
    assert_equal %w[order_confirmation staff_new_order], types

    staff = sent_mail("New order #{pending.order_number}")
    assert_equal %w[orders@acme.example owner@acme.example], staff.to
    assert_equal ["riya@example.com"], staff.reply_to
    assert_includes staff.subject, "₹500.00"
    assert_includes body_of(staff), "/admin/orders"
  end

  # F41: each time an order is flagged for review the owner hears about it, even after an earlier
  # flag was resolved; the same flag never emails twice.
  def flag_and_alert(order, reason)
    perform_enqueued_jobs do
      Order.transaction do
        order.flag_payment_review!(reason: reason)
        Notifications.deliver_later("payment_requires_review", order, payment_id: order.payments.first.id, reason: reason)
        Notifications.deliver_later("staff_payment_review", order, reason: reason)
      end
    end
  end

  def review_alerts(order, type = "staff_payment_review")
    NotificationDelivery.where(notification_type: type, record: order, status: "delivered").count
  end

  test "an order flagged again after its review was resolved alerts the owner again" do
    flag_and_alert(@order, "payment_mismatch")
    @order.resolve_review!(:confirmed, actor: @admin)
    flag_and_alert(@order, "refund_discrepancy")

    assert_equal 2, review_alerts(@order)
    assert_equal 2, review_alerts(@order, "payment_requires_review")
    assert_includes body_of(ActionMailer::Base.deliveries.select { |m| m.subject.include?("Payment needs review") }.last), "refund"
  end

  test "the same flag alerted twice emails once" do
    flag_and_alert(@order, "payment_mismatch")
    perform_enqueued_jobs { Notifications.deliver_later("staff_payment_review", @order, reason: "payment_mismatch") }

    assert_equal 1, review_alerts(@order)
  end

  test "a retried review alert reuses its delivery" do
    Order.transaction { @order.flag_payment_review!(reason: "payment_mismatch") }
    Notifications.deliver_later("staff_payment_review", @order, reason: "payment_mismatch")
    StoreMailer.stub(:payment_review, ->(*) { raise Net::SMTPServerBusy, "busy" }) { perform_enqueued_jobs }
    delivery = NotificationDelivery.find_by!(notification_type: "staff_payment_review", record: @order)
    assert_equal "failed", delivery.status
    delivery.update_columns(last_attempted_at: 10.minutes.ago)

    perform_enqueued_jobs { RecoverStalledNotificationsJob.perform_now }

    assert_equal 1, NotificationDelivery.where(notification_type: "staff_payment_review", record: @order).count
    assert_equal "delivered", delivery.reload.status
  end

  test "a late payment flags review and alerts staff with the reason" do
    late = Order.create!(user: @customer, organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    late.update_columns(status: "cancelled", inventory_released: true, total: 500)
    payment = late.payments.create!(provider: "razorpay", payment_reference: "order_l#{SecureRandom.hex(3)}", amount: 500, currency: "INR", status: "pending")

    types = notifications_from { Order.transaction { PaymentConfirmation.apply!(order: late, payment: payment, gateway_payment_id: "pay_late") } }
    assert_equal %w[payment_requires_review staff_payment_review], types
    assert_includes body_of(sent_mail("Payment needs review")), "arrived after the order had expired"
  end

  test "a duplicate payment alerts staff" do
    duplicate = @order.payments.create!(provider: "razorpay", payment_reference: "order_d#{SecureRandom.hex(3)}", amount: 1050, currency: "INR", status: "pending")
    types = notifications_from { Order.transaction { PaymentConfirmation.apply!(order: @order, payment: duplicate, gateway_payment_id: "pay_dup") } }
    assert_equal ["staff_duplicate_payment"], types
    assert_includes body_of(sent_mail("Duplicate payment")), "Refund this extra payment"
  end

  def stuck_refund(status)
    @order.payments.first.refund_operations.create!(amount: 300, currency: "INR", status: status, last_error: "Insufficient balance",
                                                    idempotency_key: "notify_#{SecureRandom.hex(6)}")
  end

  test "a failed or unconfirmed refund tells staff what happened and what to do" do
    failed = body_of(StoreMailer.refund_attention(stuck_refund("failed"), to: ["a@b.example"]))
    assert_includes failed, "Razorpay didn't refund ₹300.00"
    assert_includes failed, "Insufficient balance"

    unconfirmed = StoreMailer.refund_attention(stuck_refund("reconciliation_needed"), to: ["a@b.example"])
    assert_includes unconfirmed.subject, "Refund needs checking"
    assert_includes body_of(unconfirmed), "mark the refund failed"
  end

  # ---------------------------------------------------------------- delivery mechanics

  test "nothing is enqueued for a change that is rolled back" do
    types = notifications_from do
      Order.transaction(requires_new: true) do
        Notifications.deliver_later("order_shipped", @order)
        raise ActiveRecord::Rollback
      end
    end
    assert_empty types
  end

  test "staff emails fall back to the support email, and are skipped when there is no recipient at all" do
    @store.update_columns(business_settings: @store.business_settings.merge("order_notification_emails" => []))
    assert_equal ["help@acme.example"], @store.reload.order_notification_recipients

    @store.update_columns(storefront_config: {})
    assert_empty @store.reload.order_notification_recipients
    NotificationJob.perform_now("staff_new_order", "Order", @order.id, {})
    assert_empty ActionMailer::Base.deliveries
    assert_not NotificationDelivery.exists?(notification_type: "staff_new_order", record: @order)
  end

  test "a retried email reuses the parameters of the first attempt" do
    NotificationJob.perform_now("order_cancelled", "Order", @order.id, { "cancelled_by" => "customer" })
    delivery = NotificationDelivery.find_by!(notification_type: "order_cancelled", record: @order)
    assert_equal({ "cancelled_by" => "customer" }, delivery.metadata["params"])

    delivery.update_columns(status: "failed", last_attempted_at: 10.minutes.ago) # a failed send, to retry
    ActionMailer::Base.deliveries.clear
    NotificationJob.perform_now("order_cancelled", "Order", @order.id, {}) # as RecoverStalledNotificationsJob would before it stored params
    assert_includes body_of(ActionMailer::Base.deliveries.last), "As you requested"
  end

  test "each notification is delivered once per record" do
    2.times { NotificationJob.perform_now("order_shipped", "Order", @order.id, {}) }
    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test "deliver_later refuses unknown types and the wrong record" do
    assert_raises(ArgumentError) { Notifications.deliver_later("order_teleported", @order) }
    assert_raises(ArgumentError) { Notifications.deliver_later("order_shipped", @order.payments.first) }
  end

  # ---------------------------------------------------------------- identity

  test "no customer or staff email mentions the platform's name or domain" do
    @order.update_columns(carrier_name: "Delhivery", tracking_number: "DL1234", shipped_at: 1.day.ago, delivered_at: Time.current)
    order_return = @order.order_returns.create!(organization: @store, user: @customer, reason: "Too small", requested_at: Time.current,
                                                refund_amount: 500, status: "approved")
    mails = [
      CustomerMailer.order_confirmation(@order), CustomerMailer.order_shipped(@order), CustomerMailer.order_delivered(@order),
      CustomerMailer.order_cancelled(@order, cancelled_by: "store"), CustomerMailer.return_requested(order_return),
      CustomerMailer.return_approved(order_return), CustomerMailer.return_rejected(order_return, reason: "x"),
      CustomerMailer.return_received(order_return), CustomerMailer.payment_requires_review(@order, @order.payments.first),
      CustomerMailer.payment_failed(@order, @order.payments.first),
      StoreMailer.new_order(@order, to: ["orders@acme.example"]), StoreMailer.payment_review(@order, reason: "payment_mismatch", to: ["a@b.example"]),
      StoreMailer.duplicate_payment(@order.payments.first, to: ["a@b.example"]), StoreMailer.return_requested(order_return, to: ["a@b.example"]),
      StoreMailer.refund_attention(stuck_refund("failed"), to: ["a@b.example"]),
      StoreMailer.refund_attention(stuck_refund("reconciliation_needed"), to: ["a@b.example"]),
    ]
    mails.each do |mail|
      body = body_of(mail)
      assert_no_match(/carty/i, body, "#{mail.subject} mentions the platform")
      assert_includes body, "Acme Threads", mail.subject
      assert mail.text_part.present? && mail.html_part.present?, "#{mail.subject} has HTML and plain-text parts"
      squashed = mail.text_part.body.decoded.lines.grep(%r{\A[A-Z][A-Za-z ]+:(?!//)\S})
      assert_empty squashed, "#{mail.subject}: a label runs into its value"
    end
  end

  test "the confirmation email uses the same date format as the other emails" do
    @order.update_columns(created_at: Time.zone.parse("2026-11-13 10:00 IST"))
    body = body_of(CustomerMailer.order_confirmation(@order.reload))
    assert_includes body, "13 November 2026"
    assert_not_includes body, "November 13, 2026"
  end

  test "the confirmation email shows included GST under the total, not as an extra charge" do
    @order.update_columns(pricing_details: { "tax_details" => { "inclusive" => true } })
    body = body_of(CustomerMailer.order_confirmation(@order.reload))
    assert_includes body, "Includes ₹160.17 GST"
    assert_not_includes body, "18% GST"
  end
end

class EmailHelperTest < ActionView::TestCase
  include EmailHelper

  test "item labels leave out a product's default variant" do
    product = products(:tshirt)
    item = ->(variant_name) { OrderItem.new(product_name: "Classic Tee", product_variant: ProductVariant.new(name: variant_name, product: product)) }
    assert_equal "Classic Tee", item_label(item.call("Classic Tee - Default"))
    assert_equal "Classic Tee", item_label(item.call("Default"))
    assert_equal "Classic Tee", item_label(item.call("classic tee"))
    assert_equal "Classic Tee (Medium)", item_label(item.call("Medium"))
    assert_equal "Classic Tee", item_label(OrderItem.new(product_name: "Classic Tee"))
  end

  test "inr uses Indian digit grouping and two decimals" do
    assert_equal "₹0.00", inr(nil)
    assert_equal "₹999.50", inr(999.5)
    assert_equal "₹1,050.00", inr(1050)
    assert_equal "₹12,34,567.89", inr(BigDecimal("1234567.891"))
    assert_equal "-₹1,00,000.00", inr(-100_000)
  end
end

class OrganizationNotificationSettingsTest < ActiveSupport::TestCase
  setup { @store = organizations(:default) }

  def settings(extra) = (@store.business_settings || {}).merge(extra)

  test "order notification emails must be a list of up to 5 valid addresses" do
    assert @store.update(business_settings: settings("order_notification_emails" => ["a@shop.example", "b@shop.example"]))
    assert_not @store.update(business_settings: settings("order_notification_emails" => "a@shop.example"))
    assert_not @store.update(business_settings: settings("order_notification_emails" => ["not-an-email"]))
    assert_not @store.update(business_settings: settings("order_notification_emails" => Array.new(6) { |i| "s#{i}@shop.example" }))
  end

  test "return window must be a whole number from 0 to 90 (non-numbers are no longer accepted as 0)" do
    assert @store.update(business_settings: settings("return_window_days" => "14"))
    assert @store.update(business_settings: settings("return_window_days" => 0))
    assert_not @store.update(business_settings: settings("return_window_days" => "abc"))
    assert_not @store.update(business_settings: settings("return_window_days" => 91))
    assert_not @store.update(business_settings: settings("return_window_days" => "7.5"))
  end
end

class OrderNotificationsApiTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @admin = users(:admin)
  end

  def notification_types = enqueued_jobs.select { |j| j["job_class"] == "NotificationJob" }.map { |j| j["arguments"].first }

  test "resolving a payment review confirms the order to the customer" do
    order = Order.create!(user: users(:customer), organization: @store, shipping_address: { email: "riya@example.com" }.to_json)
    order.update_columns(status: "payment_requires_review", payment_status: "paid", total: 100)

    patch "/api/v1/orders/#{order.id}", params: { order: { status: "confirmed" } }, headers: auth_headers_for(@admin), as: :json
    assert_response :success, response.body
    assert_equal "confirmed", order.reload.status
    assert_includes notification_types, "order_confirmation"
  end

  test "admins can set and clear order notification emails" do
    patch "/api/v1/admin/storefront/config", params: { business_settings: { order_notification_emails: ["Orders@Shop.example", "owner@shop.example"] } },
                                             headers: auth_headers_for(@admin), as: :json
    assert_response :ok, response.body
    assert_equal %w[orders@shop.example owner@shop.example], @store.reload.order_notification_recipients

    patch "/api/v1/admin/storefront/config", params: { business_settings: { order_notification_emails: ["nope"] } },
                                             headers: auth_headers_for(@admin), as: :json
    assert_response :unprocessable_entity

    patch "/api/v1/admin/storefront/config", params: { business_settings: { order_notification_emails: [] } },
                                             headers: auth_headers_for(@admin), as: :json
    assert_response :ok, response.body
    assert_empty Array(@store.reload.business_settings["order_notification_emails"])
  end

  test "the launch checklist warns when nobody receives order notifications" do
    @store.update_columns(storefront_config: {}, business_settings: (@store.business_settings || {}).merge("order_notification_emails" => []))
    item = LaunchChecklist.for(@store.reload).find { |i| i.key == "order_notifications" }
    assert_equal "warn", item.status

    @store.update_columns(business_settings: @store.business_settings.merge("order_notification_emails" => ["ops@shop.example"]))
    item = LaunchChecklist.for(@store.reload).find { |i| i.key == "order_notifications" }
    assert_equal "ok", item.status
    assert_includes item.detail, "ops@shop.example"
  end
end
