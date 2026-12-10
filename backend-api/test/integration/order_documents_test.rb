require "test_helper"

# The tax invoice and GST credit notes of an order, as PDFs: for the customer it belongs to, the
# store team, and a guest holding the order's token. They carry the customer's name and address,
# so nobody else gets them.
class OrderDocumentsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:default)
    @org.update!(business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @customer = users(:customer)
  end

  def address
    { full_name: "Asha Rao", email: "asha@example.com", phone: "9876543210", address: "12 MG Road", city: "Bengaluru", state: "Karnataka", zip_code: "560001", country: "IN" }
  end

  # A paid, invoiced order, refunded in part so it has a credit note.
  def paid_order(user: @customer)
    order = Order.create!(user: user, organization: @org, shipping_address: address.to_json)
    pay(order)
  end

  def pay(order)
    order.order_items.create!(product_id: @product.id, product_variant_id: @variant.id, product_name: @product.name,
                              price: @variant.price, quantity: 2, gst_rate: 0.18) if order.order_items.empty?
    order.reload
    payment = order.payments.create!(provider: "razorpay", payment_reference: "order_doc_#{SecureRandom.hex(4)}", amount: order.total, currency: "INR", status: "pending")
    order.with_lock { payment.with_lock { PaymentConfirmation.apply!(order: order, payment: payment, gateway_payment_id: "pay_#{payment.id}") } }
    result = RefundService.process_refund(payment: payment.reload, amount: 10, reason: "Damaged", actor: users(:admin),
                                          idempotency_key: "doc-#{SecureRandom.hex(6)}")
    assert result[:success], result[:error]
    order.reload
  end

  def other_customer
    User.create!(name: "Other Customer", email_address: "other-#{SecureRandom.hex(4)}@example.com", password: "password123",
                 role: "customer", organization: @org)
  end

  def get_invoice(order, headers = {})
    get invoice_api_v1_order_url(order), headers: headers
  end

  def get_credit_note(order, note, headers = {})
    get credit_note_api_v1_order_url(order, credit_note_id: note.id), headers: headers
  end

  def assert_pdf
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF")
  end

  test "the customer downloads their order's invoice and credit note" do
    order = paid_order
    note = order.credit_notes.sole

    get_invoice(order, auth_headers_for(@customer))
    assert_pdf
    assert_includes response.headers["Content-Disposition"], "attachment"

    get_credit_note(order, note, auth_headers_for(@customer))
    assert_pdf
  end

  test "owners and staff download them too" do
    order = paid_order
    [users(:admin), users(:staff)].each do |user|
      get_invoice(order, auth_headers_for(user))
      assert_pdf
      get_credit_note(order, order.credit_notes.sole, auth_headers_for(user))
      assert_pdf
    end
  end

  test "another customer of the store gets neither" do
    order = paid_order
    headers = auth_headers_for(other_customer)

    get_invoice(order, headers)
    assert_response :forbidden
    get_credit_note(order, order.credit_notes.sole, headers)
    assert_response :forbidden
  end

  test "nobody signed in gets neither for an account's order" do
    order = paid_order

    get_invoice(order)
    assert_response :unauthorized
    get_credit_note(order, order.credit_notes.sole)
    assert_response :unauthorized
  end

  test "a guest needs the order's token" do
    items = [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }]
    post api_v1_orders_url, params: { order: { shipping_address: address }, items: items }, as: :json
    assert_response :created
    token = response.parsed_body.dig("data", "guest_token")
    order = pay(Order.find(response.parsed_body.dig("data", "id")))

    get_invoice(order)
    assert_response :unauthorized
    get_invoice(order, "X-Guest-Order-Token" => "not-the-token")
    assert_response :unauthorized

    get_invoice(order, "X-Guest-Order-Token" => token)
    assert_pdf
    get_credit_note(order, order.credit_notes.sole, "X-Guest-Order-Token" => token)
    assert_pdf
  end

  test "a credit note is only found under its own order" do
    order = paid_order
    other_order = paid_order

    get_credit_note(order, other_order.credit_notes.sole, auth_headers_for(@customer))

    assert_response :not_found
  end

  test "an order that isn't paid has no invoice yet" do
    order = Order.create!(user: @customer, organization: @org, shipping_address: address.to_json)

    get_invoice(order, auth_headers_for(@customer))

    assert_response :not_found
    assert_match(/issued once the order is paid/, response.parsed_body["error"])
  end
end
