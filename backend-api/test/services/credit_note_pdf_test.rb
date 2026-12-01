# frozen_string_literal: true

require "test_helper"

# The GST credit note PDF: it carries every Rule 53 particular, its amounts reconcile with the
# note as issued, and only those who may see the order can download it.
class CreditNotePdfTest < ActionDispatch::IntegrationTest
  include GstDocuments

  setup { setup_gst_store }

  # The whole invoice, credited when the courier brings a cash order back undelivered.
  def undelivered_order_note(state: "Maharashtra", user: @customer)
    order = shipped_cod_order(state: state, user: user)
    OrderFulfillmentService.return_to_origin!(order, actor: users(:admin), reason: "Address not found")
    order.reload.credit_notes.sole
  end

  # Part of the invoice, credited by a refund paid by hand after delivery.
  def partial_refund_note
    order = shipped_cod_order
    OrderFulfillmentService.deliver!(order, actor: @staff)
    RefundService.record_manual_refund(payment: order.reload.payments.sole, amount: BigDecimal("30"), refund_method: "upi",
                                       reference: "UPI-4471829", reason: "One shirt was damaged", actor: users(:admin),
                                       idempotency_key: SecureRandom.uuid)
    order.reload.credit_notes.sole
  end

  test "a credit note carries every particular GST requires" do
    note = undelivered_order_note
    text = pdf_text(CreditNotePdf.render(note))

    [
      "CREDIT NOTE", "Original for Recipient",
      "Carty Retail LLP", "4 Residency Road, Pune, Maharashtra 411001", "GSTIN: 27ABCDE1234F1Z5", "State: Maharashtra (27)",
      "Credit note no. #{note.credit_note_number}", "Credit note date",
      "Against invoice no. #{note.original_invoice_number}", "Invoice date", "Order no. #{note.order.order_number}",
      "Place of supply Maharashtra (27)", "Riya Sen", "12 MG Road",
      "This credit note reduces the value of tax invoice #{note.original_invoice_number} dated",
      "Reason: Returned by the courier: Address not found",
      "Classic Tee (Medium)", "6109", "(CGST + SGST)", "(2.5% + 2.5%)", "Shipping charges",
      "CGST #{Inr.format(note.cgst)} SGST #{Inr.format(note.sgst)}",
      "Credit note total #{Inr.format(note.amount)}", "Amount in words: #{Inr.in_words(note.amount)}",
      "For Carty Retail LLP", "Authorised Signatory", "Page 1 of 1",
    ].each { |particular| assert_includes text, particular }
    assert_equal note.order.total, note.amount, "an undelivered order's note credits the whole invoice"
  end

  test "a partial refund's note credits its share, and its lines add up to the note" do
    note = partial_refund_note
    text = pdf_text(CreditNotePdf.render(note))

    assert_equal BigDecimal("30"), note.amount
    assert_includes text, "Reason: One shirt was damaged"
    assert_includes text, "Taxable value credited #{Inr.format(note.taxable_value)}"
    assert_includes text, "Total GST credited #{Inr.format(note.tax_amount)}"
    assert_includes text, "Credit note total ₹30.00"
    item = note.lines.sole
    shipping_taxable = note.taxable_value - BigDecimal(item["taxable_value"].to_s)
    shipping_tax = note.tax_amount - BigDecimal(item["tax"].to_s)
    assert_includes text, "Shipping charges #{Inr.format(shipping_taxable)} 5% #{Inr.format(shipping_tax)}"
    assert_equal note.amount, note.taxable_value + note.tax_amount
  end

  test "a note against an inter-state invoice credits IGST" do
    text = pdf_text(CreditNotePdf.render(undelivered_order_note(state: "Karnataka")))

    assert_includes text, "Place of supply Karnataka (29)"
    assert_includes text, "IGST"
    assert_not_includes text, "CGST"
  end

  test "the customer, the store team and a guest with the order's token can download it; others can't" do
    note = undelivered_order_note
    order = note.order

    get credit_note_api_v1_order_url(order, credit_note_id: note.id), headers: auth_headers_for(@customer)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_includes response.headers["Content-Disposition"], "Credit-note-#{note.credit_note_number.tr('/', '-')}.pdf"
    assert response.body.start_with?("%PDF")

    get credit_note_api_v1_order_url(order, credit_note_id: note.id), headers: auth_headers_for(@staff)
    assert_response :success

    other = User.create!(email_address: "other-buyer@example.com", password: "password123", role: "customer", org_id: @store.id)
    get credit_note_api_v1_order_url(order, credit_note_id: note.id), headers: auth_headers_for(other)
    assert_response :forbidden

    guest_note = undelivered_order_note(user: nil)
    get credit_note_api_v1_order_url(guest_note.order, credit_note_id: guest_note.id)
    assert_response :unauthorized
    get credit_note_api_v1_order_url(guest_note.order, credit_note_id: guest_note.id), headers: { "X-Guest-Order-Token" => @guest_token }
    assert_response :success

    get credit_note_api_v1_order_url(order, credit_note_id: guest_note.id), headers: auth_headers_for(@customer)
    assert_response :not_found, "another order's credit note isn't reachable through this order"
  end

  test "the refund email carries the refund's credit note" do
    note = partial_refund_note
    mail = CustomerMailer.refund_processed(note.order, note.payment, note.refund_operation)

    assert_equal [CreditNotePdf.filename(note)], mail.attachments.map(&:filename)
    assert_includes mail.text_part.body.to_s, "Credit note #{note.credit_note_number}, against tax invoice #{note.original_invoice_number}, is attached"
  end
end
