# frozen_string_literal: true

# A GST credit note as a PDF, with the particulars Rule 53 of the CGST Rules requires: the
# supplier's name, address and GSTIN; the document's nature ("Credit Note"); a serial number
# unique for the financial year and the date of issue; the recipient's name and delivery address
# with state and state code; the serial number and date of the tax invoice it reduces; the
# taxable value, rate of tax and tax credited; and the supplier's signatory. Layout:
# GstDocumentPdf.
#
# The amounts are the ones the note was issued with (CreditNoteIssuer), which never change. Its
# lines are the order's items; shipping isn't kept as a line, so its credited share is the rest
# of the note's taxable value and tax.
class CreditNotePdf < GstDocumentPdf
  def self.filename(credit_note)
    "Credit-note-#{credit_note.credit_note_number.to_s.tr('/', '-')}.pdf"
  end

  def self.render(credit_note)
    new(credit_note).render
  end

  def initialize(credit_note)
    @note = credit_note
    super(credit_note.order)
  end

  private

  def title = "Credit Note"
  def document_number = @note.credit_note_number
  def document_noun = "credit note"
  def supply_type = @note.supply_type
  def place_of_supply_value = @note.place_of_supply

  def particulars
    rows = [
      ["Credit note no.", @note.credit_note_number],
      ["Credit note date", date(@note.issued_at)],
      ["Against invoice no.", @note.original_invoice_number],
      ["Invoice date", date(@note.original_invoiced_at)],
      ["Order no.", @order.order_number],
    ]
    rows << ["Place of supply", place_of_supply] if @registered
    rows
  end

  def body(pdf)
    pdf.text "This credit note reduces the value of tax invoice #{@note.original_invoice_number}" \
             "#{" dated #{date(@note.original_invoiced_at)}" if @note.original_invoiced_at}.", size: 8.5
    pdf.text "Reason: #{@note.reason}", size: 8.5 if @note.reason.present?
    pdf.move_down 8
    lines(pdf)
    totals(pdf)
  end

  # ---- Lines ---------------------------------------------------------------------------------

  def lines(pdf)
    rows = item_rows + remainder_rows
    if @registered
      lines_table(pdf, ["#", "Description", "HSN", "Taxable value", rate_heading, "GST", "Amount"], rows, [16, nil, 50, 70, 64, 60, 70])
    else
      lines_table(pdf, ["#", "Description", "HSN", "Amount"], rows.map { |r| r.first(3) + [r.last] }, [16, nil, 60, 90])
    end
  end

  def item_rows
    Array(@note.lines).each_with_index.map do |line, index|
      line = line.to_h.stringify_keys
      taxable = decimal(line["taxable_value"])
      tax = decimal(line["tax"])
      item = items_by_key[line["key"].to_s]
      [(index + 1).to_s, item ? item_label(item) : "Item", (line["hsn_code"].presence || item&.hsn_code).to_s,
       money(taxable), rate_label(line["rate"]), money(tax), money(taxable + tax),]
    end
  end

  # What the note credits beyond its item lines: the shipping charge's share.
  def remainder_rows
    taxable = decimal(@note.taxable_value) - Array(@note.lines).sum(ZERO) { |l| decimal(l.to_h.stringify_keys["taxable_value"]) }
    tax = decimal(@note.tax_amount) - Array(@note.lines).sum(ZERO) { |l| decimal(l.to_h.stringify_keys["tax"]) }
    return [] if taxable.zero? && tax.zero?

    shipping = order_tax["shipping"].is_a?(Hash) ? order_tax["shipping"] : {}
    rate = shipping["method"] == "proportional" ? "As items" : rate_label(shipping["rate"])
    label = @order.shipping_fee.to_d.positive? ? "Shipping charges" : "Rounding"
    [["", label, "", money(taxable), rate, money(tax), money(taxable + tax)]]
  end

  def items_by_key
    @items_by_key ||= @order.order_items.includes(:product_variant).index_by { |item| (item.product_variant_id || item.product_id).to_s }
  end

  def order_tax
    @order_tax ||= begin
      details = @order.pricing_details.is_a?(String) ? JSON.parse(@order.pricing_details) : @order.pricing_details.to_h
      details["tax_details"].is_a?(Hash) ? details["tax_details"] : {}
    end
  end

  # ---- Totals --------------------------------------------------------------------------------

  def totals(pdf)
    rows = []
    if @registered
      unsplit = @note.cgst.zero? && @note.sgst.zero? && @note.igst.zero? ? @note.tax_amount : nil
      rows << ["Taxable value credited", money(@note.taxable_value)]
      rows.concat(tax_head_rows(cgst: @note.cgst, sgst: @note.sgst, igst: @note.igst, unsplit: unsplit))
      rows << ["Total GST credited", money(@note.tax_amount)]
      round_off = decimal(@note.amount) - decimal(@note.taxable_value) - decimal(@note.tax_amount)
      rows << ["Rounding", money(round_off)] unless round_off.zero?
    end
    rows << ["Credit note total", money(@note.amount)]

    totals_table(pdf, rows)
    pdf.text "Amount in words: #{Inr.in_words(@note.amount)}", size: 8.5, style: :bold
    pdf.move_down 4
    pdf.text "The supplier is not registered under GST, so no GST is credited.", size: 8, color: "555555" unless @registered
  end
end
