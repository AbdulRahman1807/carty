# frozen_string_literal: true

require "test_helper"

# The GST tax invoice PDF: it carries every Rule 46 particular, its amounts reconcile with the
# order, it keeps the seller details it was issued with, and only those who may see the order
# can download it.
class TaxInvoicePdfTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include GstDocuments

  setup { setup_gst_store }

  test "an intra-state invoice carries every particular GST requires" do
    order = shipped_cod_order
    text = pdf_text(TaxInvoicePdf.render(order))

    [
      "TAX INVOICE", "Original for Recipient",
      "Carty Retail LLP", "4 Residency Road, Pune, Maharashtra 411001", "GSTIN: 27ABCDE1234F1Z5", "State: Maharashtra (27)",
      "Invoice no. #{order.invoice_number}", "Invoice date", "Order no. #{order.order_number}",
      "Riya Sen", "12 MG Road", "Place of supply Maharashtra (27)", "Reverse charge No",
      "Classic Tee (Medium)", "6109", "2 Nos", "(CGST + SGST)", "(2.5% + 2.5%)",
      "CGST", "SGST", "Invoice total #{Inr.format(order.total)}", "Amount in words: #{Inr.in_words(order.total)}",
      "For Carty Retail LLP", "Authorised Signatory", "Page 1 of 1",
    ].each { |particular| assert_includes text, particular }
    assert_not_includes text, "IGST"
  end

  test "the invoice's amounts reconcile with the order" do
    order = shipped_cod_order
    tax = order.pricing_details["tax_details"]
    text = pdf_text(TaxInvoicePdf.render(order))

    lines = tax["lines"] + [tax["shipping"]]
    assert_equal(order.total, lines.sum { |line| BigDecimal(line["taxable_value"].to_s) + BigDecimal(line["tax"].to_s) })
    assert_equal order.tax, BigDecimal(tax["components"]["cgst"].to_s) + BigDecimal(tax["components"]["sgst"].to_s)
    assert_includes text, "Total taxable value #{Inr.format(tax['taxable_amount'])}"
    assert_includes text, "CGST #{Inr.format(tax['components']['cgst'])} SGST #{Inr.format(tax['components']['sgst'])} Total GST #{Inr.format(order.tax)}"
  end

  test "delivery to another state is taxed as IGST, with that state as the place of supply" do
    text = pdf_text(TaxInvoicePdf.render(shipped_cod_order(state: "Karnataka")))

    assert_includes text, "Place of supply Karnataka (29)"
    assert_includes text, "IGST rate"
    assert_includes text, "IGST"
    assert_not_includes text, "CGST"
  end

  test "a coupon shows as the items' discount, already taken off the taxable value" do
    Coupon.create!(org_id: @store.id, code: "TEN", discount_type: "fixed_amount", discount_value: 10)
    order = shipped_cod_order(coupon: "TEN")
    text = pdf_text(TaxInvoicePdf.render(order))

    assert_equal BigDecimal("10"), order.discount
    assert_includes text, "Coupon discount TEN, deducted above -₹10.00"
    assert_includes text, "₹10.00"
  end

  test "a store not registered for GST gets a plain invoice without GST particulars" do
    @store.update!(storefront_config: @store.storefront_config.deep_merge("legal" => { "gst_exempt" => true, "gstin" => nil }))
    text = pdf_text(TaxInvoicePdf.render(shipped_cod_order))

    assert_includes text, "INVOICE"
    assert_includes text, "not registered under GST"
    ["TAX INVOICE", "GSTIN", "Place of supply", "CGST", "Taxable value"].each { |absent| assert_not_includes text, absent }
  end

  test "an issued invoice keeps the seller details it was issued with" do
    order = shipped_cod_order
    @store.update!(storefront_config: @store.storefront_config.deep_merge("legal" => { "legal_entity_name" => "Renamed Pvt Ltd" }))

    assert_equal "Carty Retail LLP", order.reload.invoice_seller["legal_name"]
    assert_includes pdf_text(TaxInvoicePdf.render(order)), "Carty Retail LLP"
  end

  test "an order without a tax invoice can't be rendered" do
    order = Order.create!(user: @customer, organization: @store, shipping_address: gst_address.to_json)

    assert_raises(TaxInvoicePdf::NotIssued) { TaxInvoicePdf.render(order) }
  end

  test "the customer, the store team and a guest with the order's token can download it; others can't" do
    order = shipped_cod_order

    get invoice_api_v1_order_url(order), headers: auth_headers_for(@customer)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_includes response.headers["Content-Disposition"], "Invoice-#{order.invoice_number.tr('/', '-')}.pdf"
    assert response.body.start_with?("%PDF")

    get invoice_api_v1_order_url(order), headers: auth_headers_for(@staff)
    assert_response :success

    other = User.create!(email_address: "other-buyer@example.com", password: "password123", role: "customer", org_id: @store.id)
    get invoice_api_v1_order_url(order), headers: auth_headers_for(other)
    assert_response :forbidden

    guest_order = shipped_cod_order(user: nil)
    get invoice_api_v1_order_url(guest_order)
    assert_response :unauthorized
    get invoice_api_v1_order_url(guest_order), headers: { "X-Guest-Order-Token" => @guest_token }
    assert_response :success
  end

  test "an order not invoiced yet has no invoice to download" do
    post api_v1_orders_url, params: { order: { shipping_address: gst_address, payment_method: "cash_on_delivery" },
                                      items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 1 }], },
                            headers: auth_headers_for(@customer), as: :json
    order = Order.find(response.parsed_body.dig("data", "id"))

    get invoice_api_v1_order_url(order), headers: auth_headers_for(@customer)

    assert_response :not_found
    assert_equal "The tax invoice is issued once the order is paid, or shipped for cash on delivery.", response.parsed_body["error"]
  end

  test "the invoice is attached to the email sent when it is issued, once" do
    order = shipped_cod_order

    shipped = CustomerMailer.order_shipped(order)
    assert_equal [TaxInvoicePdf.filename(order)], shipped.attachments.map(&:filename)
    assert_includes shipped.text_part.body.to_s, "Your tax invoice #{order.invoice_number} is attached"

    assert_empty CustomerMailer.order_confirmation(order).attachments, "a cash order's confirmation goes out before it is invoiced"
  end
end
