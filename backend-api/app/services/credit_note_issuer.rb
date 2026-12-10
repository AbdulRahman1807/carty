# frozen_string_literal: true

# Issues GST credit notes against an order's tax invoice:
# - for a processed refund (issue_for_refund!), called from RefundService.apply_refund_success!
#   inside the order + payment row locks, so it runs exactly once per refund;
# - for a cash-on-delivery order the courier brought back undelivered (issue_for_undelivered!):
#   its invoice was issued at shipment, nothing was paid, and the whole supply is reversed.
# Either way the number is allocated in the same transaction (gapless).
#
# A refund for a return (refund_op.order_return) reverses the returned lines' own taxable value
# and tax, valued as the return was (ReturnValuation), and shipping when the last units came
# back. A refund for less than the return's value scales those lines down. A return refund for
# more than its value (the owner's choice) and an order priced before line snapshots fall back
# to the proportional reversal below.
#
# Any other refund reverses tax in proportion to the credited share of the invoice total, computed
# CUMULATIVELY: each note reverses round(X * credited_so_far / total) minus what earlier
# notes already reversed. Partial refunds therefore never drift, and once the whole invoice
# value is credited the notes sum exactly to the original invoice's taxable value and tax.
#
# No credit note is issued when:
#   - the order has no tax invoice (nothing to credit against), or
#   - the payment is a duplicate (it was never part of the invoiced supply).
# Nothing beyond the invoice total is credited (an excess refund is flagged as a discrepancy).
class CreditNoteIssuer
  ZERO = BigDecimal("0")

  def self.issue_for_refund!(refund_op)
    return nil if refund_op.payment.duplicate_of_payment_id.present?
    return refund_op.credit_note if refund_op.credit_note

    new(refund_op.payment.order, amount: refund_op.amount, reason: refund_op.reason,
                                 payment: refund_op.payment, refund_op: refund_op).issue!
  end

  # The rest of the invoice, for an order returned undelivered with nothing paid.
  def self.issue_for_undelivered!(order)
    new(order, amount: order.total, reason: order.cancellation_reason.presence || "Returned undelivered").issue!
  end

  def initialize(order, amount:, reason:, payment: nil, refund_op: nil)
    @order = order
    @amount = BigDecimal(amount.to_s)
    @reason = reason
    @payment = payment
    @refund_op = refund_op
  end

  def issue!
    return nil if @order.invoice_number.blank?

    invoice_total = BigDecimal(@order.total.to_s)
    return nil unless invoice_total.positive?

    previously_credited = @order.credit_notes.sum(:amount).to_d
    remaining = [invoice_total - previously_credited, ZERO].max
    amount = [@amount, remaining].min
    return nil unless amount.positive?

    create_note(amount, **(itemized_reversal(amount) || proportional_reversal(amount, previously_credited, invoice_total)))
  end

  private

  # The note's share of every invoice line, by how much of the invoice it credits.
  def proportional_reversal(amount, previously_credited, invoice_total)
    ratio_before = previously_credited / invoice_total
    ratio_after = [previously_credited + amount, invoice_total].min / invoice_total

    tax = tax_details
    components = tax["components"].is_a?(Hash) ? tax["components"] : {}
    split = lambda { |value| portion(value, ratio_before, ratio_after) }

    # Components must add up to the note's tax exactly. Rounding each component on its own
    # can overshoot by a paisa (e.g. 0.08 + 0.08 vs 0.15), so: inter-state notes put all tax
    # in IGST; intra-state notes apportion CGST cumulatively and SGST takes the remainder
    # (cumulative sums still equal the invoice's); unsplit invoices stay unsplit.
    note_tax = split.call(tax["tax_amount"] || @order.tax)
    note_cgst = note_sgst = note_igst = ZERO
    if components["igst"].to_d.positive?
      note_igst = note_tax
    elsif components["cgst"].to_d.positive? || components["sgst"].to_d.positive?
      note_cgst = [split.call(components["cgst"]), note_tax].min
      note_sgst = note_tax - note_cgst
    end

    { taxable_value: split.call(tax["taxable_amount"]), tax_amount: note_tax, cgst: note_cgst, sgst: note_sgst, igst: note_igst,
      lines: Array(tax["lines"]).map { |l| credit_line(l, ratio_before, ratio_after) }, }
  end

  def create_note(amount, taxable_value:, tax_amount:, cgst:, sgst:, igst:, lines:)
    tax = tax_details
    issued_at = Time.current
    CreditNote.create!(
      org_id: @order.org_id,
      order: @order,
      payment: @payment,
      refund_operation: @refund_op,
      credit_note_number: InvoiceSequence.next_number!(@order.organization, at: issued_at, document_type: "credit_note"),
      fiscal_year: InvoiceSequence.fiscal_year_for(issued_at),
      issued_at: issued_at,
      original_invoice_number: @order.invoice_number,
      original_invoiced_at: @order.invoiced_at,
      amount: amount,
      taxable_value: taxable_value,
      tax_amount: tax_amount,
      cgst: cgst,
      sgst: sgst,
      igst: igst,
      supply_type: tax["supply_type"],
      place_of_supply: tax["place_of_supply"],
      lines: lines,
      reason: @reason
    )
  end

  # The note's figures for a return refund: the returned lines (and shipping, if it went back),
  # scaled by amount / the return's value. nil when the proportional reversal applies instead.
  def itemized_reversal(amount)
    order_return = @refund_op&.order_return
    return nil unless order_return

    valuation = OrderReturnService.valuation(order_return)
    return nil unless valuation.itemized? && valuation.amount.positive? && amount <= valuation.amount

    factor = amount / valuation.amount
    scale = ->(value) { (BigDecimal(value.to_s) * factor).round(2, BigDecimal::ROUND_HALF_UP) }
    lines = valuation.lines.map do |l|
      l.slice("key", "hsn_code", "rate").merge("taxable_value" => scale.call(l["taxable_value"]), "tax" => scale.call(l["tax"]))
    end
    parts = lines + [valuation.shipping].compact.map { |sh| { "taxable_value" => scale.call(sh["taxable_value"]), "tax" => scale.call(sh["tax"]) } }
    note_tax = parts.sum(ZERO) { |p| p["tax"] }
    # Rounding each part may leave the note a paisa off the refund; the taxable value takes it.
    taxable = amount - note_tax

    { taxable_value: taxable, tax_amount: note_tax, lines: lines, **components_for(note_tax) }
  end

  # Splits a note's tax the way the invoice was split.
  def components_for(note_tax)
    components = tax_details["components"].is_a?(Hash) ? tax_details["components"] : {}
    if components["igst"].to_d.positive?
      { cgst: ZERO, sgst: ZERO, igst: note_tax }
    elsif components["cgst"].to_d.positive? || components["sgst"].to_d.positive?
      cgst = (note_tax / 2).round(2, BigDecimal::ROUND_HALF_UP)
      { cgst: cgst, sgst: note_tax - cgst, igst: ZERO }
    else
      { cgst: ZERO, sgst: ZERO, igst: ZERO }
    end
  end

  def tax_details
    pd = @order.pricing_details
    pd = (JSON.parse(pd) rescue {}) if pd.is_a?(String)
    details = pd.is_a?(Hash) ? pd["tax_details"] : nil
    details.is_a?(Hash) ? details.deep_stringify_keys : {}
  end

  def portion(value, ratio_before, ratio_after)
    v = BigDecimal((value || 0).to_s)
    (v * ratio_after).round(2, BigDecimal::ROUND_HALF_UP) - (v * ratio_before).round(2, BigDecimal::ROUND_HALF_UP)
  end

  def credit_line(line, ratio_before, ratio_after)
    l = line.to_h.stringify_keys
    {
      "key" => l["key"], "hsn_code" => l["hsn_code"], "rate" => l["rate"],
      "taxable_value" => portion(l["taxable_value"], ratio_before, ratio_after),
      "tax" => portion(l["tax"], ratio_before, ratio_after),
    }
  end
end
