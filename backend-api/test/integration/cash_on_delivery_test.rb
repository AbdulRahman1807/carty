# frozen_string_literal: true

require "test_helper"

# Cash on delivery, end to end through the API: the store offers it, the customer chooses it at
# checkout, the order is confirmed straight away, invoiced when it ships, paid when it is
# delivered, and cancelled (with nothing to refund) when the courier brings it back.
class CashOnDeliveryTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @customer = users(:customer)
    @owner = users(:admin)
    @staff = users(:staff)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @address = { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210", address: "12 MG Road",
                 city: "Bengaluru", state: "Karnataka", zip_code: "560001", }
    offer_cod!
  end

  def offer_cod!(enabled: true, max: nil)
    @store.update!(business_settings: @store.business_settings.merge("cod_enabled" => enabled, "cod_max_order_value" => max))
  end

  def items(quantity: 2)
    [{ product_id: @product.id, product_variant_id: @variant.id, quantity: quantity }]
  end

  def place_order(payment_method: "cash_on_delivery", address: @address, quantity: 2, user: @customer)
    post api_v1_orders_url, params: { order: { shipping_address: address, payment_method: payment_method }, items: items(quantity: quantity) },
                            headers: auth_headers_for(user), as: :json
  end

  def place_cod_order!
    place_order
    assert_response :created
    Order.find(response.parsed_body.dig("data", "id"))
  end

  def enqueued_notification_types
    enqueued_jobs.select { |j| j["job_class"] == "NotificationJob" }.map { |j| j["arguments"].first }
  end

  def ship!(order, carrier: "Delhivery", tracking: "1234567890123")
    OrderFulfillmentService.ship!(order, carrier_name: carrier, tracking_number: tracking, actor: @staff)
    order.reload
  end

  # ------------------------------------------------------------------ checkout

  test "the order preview says whether cash on delivery is available, and why not" do
    post preview_api_v1_orders_url, params: { items: items, shipping_address: @address }, headers: auth_headers_for(@customer), as: :json
    assert_response :success
    assert_equal({ "available" => true, "reason" => nil }, response.parsed_body.dig("data", "cash_on_delivery"))

    offer_cod!(max: "50")
    post preview_api_v1_orders_url, params: { items: items, shipping_address: @address }, headers: auth_headers_for(@customer), as: :json
    assert_equal false, response.parsed_body.dig("data", "cash_on_delivery", "available")
    assert_equal "Cash on delivery is available for orders up to ₹50.00", response.parsed_body.dig("data", "cash_on_delivery", "reason")

    offer_cod!
    post preview_api_v1_orders_url, params: { items: items, shipping_address: @address.except(:phone) }, headers: auth_headers_for(@customer), as: :json
    assert_match(/phone number/, response.parsed_body.dig("data", "cash_on_delivery", "reason"))

    offer_cod!(enabled: false)
    post preview_api_v1_orders_url, params: { items: items, shipping_address: @address }, headers: auth_headers_for(@customer), as: :json
    assert_equal "Cash on delivery isn't offered by this store", response.parsed_body.dig("data", "cash_on_delivery", "reason")
  end

  test "a cash-on-delivery order is confirmed when placed, holds its stock and empties the cart" do
    cart = @customer.cart || @customer.create_cart!(organization: @store)
    cart.cart_items.destroy_all
    cart.cart_items.create!(product: @product, product_variant: @variant, price: @variant.price, quantity: 2)
    stock = @variant.stock

    order = place_cod_order!

    assert_equal %w[confirmed unpaid cash_on_delivery], [order.status, order.payment_status, order.payment_method]
    assert_nil order.expires_at, "a cash-on-delivery order doesn't expire like an unpaid online checkout"
    assert_nil order.invoice_number, "the tax invoice is issued when it ships"
    assert_equal order.total, order.amount_due_on_delivery
    assert_equal BigDecimal(order.total.to_s), BigDecimal(response.parsed_body.dig("data", "amount_due_on_delivery"))
    assert_equal stock - 2, @variant.reload.stock
    assert_empty cart.reload.cart_items, "the purchased items leave the cart once the order is confirmed"
    assert_empty order.payments
    assert_equal %w[order_confirmation staff_new_order], enqueued_notification_types
    assert order.order_fulfillment_events.exists?(to_status: "confirmed")
  end

  test "the confirmation email tells the customer how much cash to keep ready" do
    order = place_cod_order!
    perform_enqueued_jobs(only: NotificationJob)

    mail = ActionMailer::Base.deliveries.find { |m| m.to == ["riya@example.com"] && m.subject.include?("Order Confirmed") }
    body = mail.text_part.body.decoded
    assert_includes body, "Cash on delivery"
    assert_includes body, "keep #{Inr.format(order.total)} ready"
    assert_not_includes body, "Paid (Verified)"
  end

  test "cash on delivery is refused when the store doesn't offer it or the order is over its limit" do
    offer_cod!(enabled: false)
    assert_no_difference -> { Order.count } do
      place_order
    end
    assert_response :unprocessable_entity
    assert_includes response.body, "Cash on delivery isn't offered by this store"

    offer_cod!(max: "50")
    stock = @variant.reload.stock
    place_order
    assert_response :unprocessable_entity
    assert_includes response.body, "orders up to ₹50.00"
    assert_equal stock, @variant.reload.stock, "a refused order reserves nothing"
  end

  # F49. Checkout refuses any delivery outside India before payment is considered, so these two
  # are the service's own refusals, the ones checkout's preview shows.
  test "cash on delivery is not offered for a delivery outside India" do
    abroad = @address.merge(country: "US", city: "New York", state: "New York", zip_code: "10001")
    availability = CashOnDelivery.availability(organization: @store, total: 500, address: abroad)
    assert_not availability.available
    assert_equal "Cash on delivery is only available for deliveries in India", availability.reason
    assert CashOnDelivery.availability(organization: @store, total: 500, address: @address.merge(country: "IN")).available
  end

  # A ₹0 order can't be placed at all (PricingService refuses totals under ₹1).
  test "cash on delivery is not offered when there is nothing to pay" do
    availability = CashOnDelivery.availability(organization: @store, total: 0, address: @address)
    assert_not availability.available
    assert_equal "Nothing to pay on delivery for this order", availability.reason
    assert CashOnDelivery.availability(organization: @store, total: 1, address: @address).available
  end

  test "cash on delivery doesn't need Razorpay, and an online order still does" do
    ENV.delete("RAZORPAY_KEY_ID")

    place_order
    assert_response :created

    place_order(payment_method: "online")
    assert_response :unprocessable_entity
    assert_includes response.body, "can't accept payments right now"
  end

  test "an unknown payment method is refused" do
    place_order(payment_method: "cheque")
    assert_response :unprocessable_entity
    assert_includes response.body, "Choose how to pay"
  end

  test "a cash-on-delivery order can't be sent to Razorpay for payment" do
    order = place_cod_order!

    post "/api/v1/payments/create_order", params: { order_id: order.id }, headers: auth_headers_for(@customer), as: :json
    assert_response :unprocessable_entity
    assert_includes response.body, "This order is paid in cash on delivery"
  end

  test "a guest can check out with cash on delivery" do
    post api_v1_orders_url, params: { order: { shipping_address: @address, payment_method: "cash_on_delivery" }, items: items }, as: :json
    assert_response :created
    assert_equal "confirmed", response.parsed_body.dig("data", "status")
    assert response.parsed_body.dig("data", "guest_token").present?
  end

  # ------------------------------------------------------------------ fulfilment

  test "shipping issues the tax invoice and a listed courier gets its tracking link" do
    order = ship!(place_cod_order!, carrier: "delhivery", tracking: "1234567890123")

    assert order.invoice_number.present?, "GST: the invoice is issued by the time the goods leave"
    assert_equal "Delhivery", order.carrier_name, "the courier is saved as the list spells it"
    assert_equal "https://www.delhivery.com/track-v2/package/1234567890123", order.tracking_url
    assert_equal "unpaid", order.payment_status
  end

  test "delivering records the cash the courier collected and marks the order paid" do
    order = ship!(place_cod_order!)

    OrderFulfillmentService.deliver!(order, actor: @staff)
    order.reload

    assert_equal %w[delivered paid], [order.status, order.payment_status]
    payment = order.payments.sole
    assert_equal ["cash_on_delivery", "completed", order.total], [payment.provider, payment.status, payment.amount]
    assert_equal BigDecimal("0"), order.amount_due_on_delivery
    event = order.order_fulfillment_events.find_by!(event_type: "payment_collected")
    assert_equal @staff, event.user

    assert_no_difference -> { Payment.count } do
      OrderFulfillmentService.deliver!(order, actor: @staff)
    end
  end

  test "cash payments are never audited against Razorpay" do
    order = ship!(place_cod_order!)
    OrderFulfillmentService.deliver!(order, actor: @staff)
    cash = order.payments.sole

    assert_not_includes Payment.eligible_for_active_refund_audit, cash
    cash.update_columns(status: "refunded", updated_at: 10.days.ago)
    assert_not_includes Payment.eligible_for_settled_refund_audit, cash
  end

  test "the customer can cancel before it ships, and is emailed" do
    order = place_cod_order!
    clear_enqueued_jobs
    stock = @variant.reload.stock

    patch cancel_api_v1_order_url(order), params: { reason: "Ordered by mistake" }, headers: auth_headers_for(@customer), as: :json
    assert_response :success
    assert_equal "cancelled", order.reload.status
    assert_equal stock + 2, @variant.reload.stock
    assert_includes enqueued_notification_types, "order_cancelled"
    assert_no_enqueued_jobs(only: CancellationRefundJob)
  end

  # ------------------------------------------------------------------ returned by the courier (RTO)

  test "a parcel the courier brings back cancels the order, restocks it and reverses the invoice" do
    order = ship!(place_cod_order!)
    stock = @variant.reload.stock
    clear_enqueued_jobs

    patch return_to_origin_api_v1_order_url(order), params: { reason: "Customer refused the parcel" }, headers: auth_headers_for(@staff), as: :json
    assert_response :success
    order.reload

    assert_equal "cancelled", order.status
    assert_equal "Returned by the courier: Customer refused the parcel", order.cancellation_reason
    assert_equal stock + 2, @variant.reload.stock
    credit_note = order.credit_notes.sole
    assert_equal [order.total, order.invoice_number, nil, nil], [credit_note.amount, credit_note.original_invoice_number, credit_note.payment_id, credit_note.refund_operation_id]
    assert_equal BigDecimal(order.tax.to_s), credit_note.tax_amount, "the whole invoice's tax is reversed"
    assert_no_enqueued_jobs(only: CancellationRefundJob)
    assert_equal ["order_cancelled"], enqueued_notification_types
    assert_equal "order.returned_to_origin", ActivityEvent.where(subject: order).last.action
    assert order.order_fulfillment_events.exists?(event_type: "returned_to_origin")

    perform_enqueued_jobs(only: NotificationJob)
    body = ActionMailer::Base.deliveries.last.text_part.body.decoded
    assert_includes body, "couldn't deliver order #{order.order_number}"
    assert_not_includes body, "refund", "nothing was paid, so nothing is refunded"

    patch return_to_origin_api_v1_order_url(order), headers: auth_headers_for(@staff), as: :json
    assert_response :success
    assert_equal 1, order.credit_notes.count, "marking it again changes nothing"
  end

  test "a damaged parcel can come back without being restocked" do
    order = ship!(place_cod_order!)
    stock = @variant.reload.stock

    patch return_to_origin_api_v1_order_url(order), params: { restock: false }, headers: auth_headers_for(@staff), as: :json
    assert_response :success
    assert_equal stock, @variant.reload.stock
    assert order.reload.inventory_released?
  end

  test "a prepaid parcel that comes back is refunded in full" do
    order = Order.create!(user: @customer, organization: @store, shipping_address: @address.to_json)
    order.order_items.create!(product: @product, product_variant: @variant, product_name: @product.name, price: 500, quantity: 1, total: 500)
    order.update_columns(status: "shipped", payment_status: "paid", total: 500, subtotal: 500)
    order.payments.create!(provider: "razorpay", payment_reference: "order_rto_#{SecureRandom.hex(3)}", gateway_payment_id: "pay_rto_1",
                           amount: 500, currency: "INR", status: "completed")

    assert_enqueued_with(job: CancellationRefundJob, args: [order.id, @owner.id]) do
      OrderFulfillmentService.return_to_origin!(order, actor: @owner, reason: "Address not found")
    end
    assert_equal "cancelled", order.reload.status
  end

  test "only a shipped order can be marked returned by the courier, and only by the store team" do
    order = place_cod_order!

    patch return_to_origin_api_v1_order_url(order), headers: auth_headers_for(@staff), as: :json
    assert_response :unprocessable_entity
    assert_includes response.body, "Only a shipped order"

    ship!(order)
    patch return_to_origin_api_v1_order_url(order), headers: auth_headers_for(@customer), as: :json
    assert_response :forbidden
    assert_equal "shipped", order.reload.status
  end

  # ------------------------------------------------------------------ refunds of cash payments

  def delivered_cod_order
    order = ship!(place_cod_order!)
    OrderFulfillmentService.deliver!(order, actor: @staff)
    order.reload
  end

  def approved_return(order)
    order_return = OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @staff)
    order_return.reload
  end

  test "a cash-paid return is refunded by the team, who say how, and the refund is recorded" do
    order = delivered_cod_order
    order_return = approved_return(order)

    patch receive_api_v1_order_return_url(order_return), params: { restock: true }, headers: auth_headers_for(@staff), as: :json
    assert_response :unprocessable_entity
    assert_includes response.body, "paid in cash on delivery"

    patch receive_api_v1_order_return_url(order_return), params: { restock: true, refund_method: "upi", refund_reference: "UPI-4471829" },
                                                          headers: auth_headers_for(@staff), as: :json
    assert_response :success
    perform_enqueued_jobs(only: ReturnRefundJob)

    refund = order.payments.sole.refund_operations.sole
    assert_equal ["processed", "upi", "UPI-4471829", order_return.reload.refund_amount], [refund.status, refund.refund_method, refund.external_reference, refund.amount]
    assert refund.manual?
    assert_equal "refunded", order.reload.payment_status
    assert_equal refund, order.credit_notes.sole.refund_operation

    perform_enqueued_jobs(only: NotificationJob)
    mail = ActionMailer::Base.deliveries.find { |m| m.subject.include?("Refund Processed") }
    body = mail.text_part.body.decoded
    assert_includes body, "by UPI"
    assert_includes body, "UPI-4471829"
    assert_not_includes body, "5-7 business days"
  end

  test "a return's refund reference that is too long is refused when received, before anything is restocked" do
    order = delivered_cod_order
    order_return = approved_return(order)

    patch receive_api_v1_order_return_url(order_return), params: { restock: true, refund_method: "upi", refund_reference: "U" * 101 },
                                                          headers: auth_headers_for(@staff), as: :json

    assert_response :unprocessable_entity
    assert_includes response.body, "at most 100 characters"
    assert_equal "approved", order_return.reload.status
  end

  test "a cash payment can't be refunded through Razorpay" do
    payment = delivered_cod_order.payments.sole

    result = RefundService.process_refund(payment: payment, amount: payment.amount, idempotency_key: "cod_rzp_#{payment.id}")
    assert_not result[:success]
    assert_match(/collected in cash on delivery/, result[:error])
    assert_empty payment.refund_operations
  end

  test "the owner records a refund paid by bank transfer for a cash payment" do
    payment = delivered_cod_order.payments.sole

    post "/api/v1/payments/refund", params: { payment_id: payment.id, amount: "10.00", refund_method: "bank_transfer", refund_reference: "UTR998877",
                                              reason: "Goodwill", idempotency_key: "manual_refund_#{payment.id}_1", },
                                    headers: auth_headers_for(@owner), as: :json
    assert_response :success
    refund = payment.refund_operations.sole
    assert_equal ["bank_transfer", "UTR998877", BigDecimal("10")], [refund.refund_method, refund.external_reference, refund.amount]
    assert_equal "partially_refunded", payment.reload.status
    assert_equal "payment.refund_recorded", ActivityEvent.where(subject: payment).last.action

    post "/api/v1/payments/refund", params: { payment_id: payment.id, amount: "10.00", refund_method: "bank_transfer",
                                              idempotency_key: "manual_refund_#{payment.id}_1", },
                                    headers: auth_headers_for(@owner), as: :json
    assert_response :success
    assert_equal 1, payment.refund_operations.count, "the same idempotency key records the refund once"

    post "/api/v1/payments/refund", params: { payment_id: payment.id, amount: "10.00", refund_method: "cheque", idempotency_key: "manual_refund_#{payment.id}_2" },
                                    headers: auth_headers_for(@owner), as: :json
    assert_response :unprocessable_entity
    assert_includes response.body, "UPI, bank transfer or cash"
  end

  # ------------------------------------------------------------------ store-created orders

  test "the store team can create a cash-on-delivery order for a customer" do
    address = @customer.addresses.create!(full_name: "Riya Sen", phone_number: "9876543210", address_line_1: "12 MG Road", city: "Bengaluru",
                                          state: "Karnataka", postal_code: "560001", country: "IN")
    post api_v1_admin_orders_url, params: { customer_id: @customer.id, address_id: address.id, items: items, payment_method: "cash_on_delivery" },
                                  headers: auth_headers_for(@staff), as: :json
    assert_response :created
    order = Order.find(response.parsed_body.dig("data", "id"))
    assert_equal %w[confirmed cash_on_delivery], [order.status, order.payment_method]
    assert_nil order.expires_at
    assert_includes enqueued_notification_types, "order_confirmation"
    assert_not_includes enqueued_notification_types, "order_payment_request"
    assert_equal @staff, order.order_fulfillment_events.find_by(to_status: "confirmed").user
  end

  # ------------------------------------------------------------------ settings

  test "the cash-on-delivery limit must be a positive amount or blank" do
    @store.business_settings = @store.business_settings.merge("cod_max_order_value" => "-5")
    assert_not @store.valid?
    @store.business_settings = @store.business_settings.merge("cod_max_order_value" => "")
    assert @store.valid?
    assert_nil CashOnDelivery.max_order_value(@store)
  end

  test "the storefront tells checkout whether cash on delivery is offered" do
    assert_equal true, PublicStorefrontConfig.new(@store).as_json.dig(:policies, :cash_on_delivery)
    offer_cod!(enabled: false)
    assert_equal false, PublicStorefrontConfig.new(@store.reload).as_json.dig(:policies, :cash_on_delivery)
  end
end
