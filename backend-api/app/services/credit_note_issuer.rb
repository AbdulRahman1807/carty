# frozen_string_literal: true

# Issues the GST credit note for a processed refund. Called from
# RefundService.apply_refund_success! inside the order + payment row locks, so it runs
# exactly once per refund and its number is allocated in the same transaction (gapless).
#
# Tax reversal is proportional to the refunded share of the invoice total, computed
# CUMULATIVELY: each note reverses round(X * refunded_so_far / total) minus what earlier
# notes already reversed. Partial refunds therefore never drift, and once the whole invoice
# value is refunded the notes sum exactly to the original invoice's taxable value and tax.
#
# No credit note is issued when:
#   - the order has no tax invoice (nothing to credit against), or
#   - the payment is a duplicate (it was never part of the invoiced supply).
# Refunds beyond the invoice total are not credited (the excess is flagged as a discrepancy).
class CreditNoteIssuer
  ZERO = BigDecimal("0")

  def self.issue_for_refund!(refund_op)
    new(refund_op).issue!
  end

  def initialize(refund_op)
    @refund_op = refund_op
    @payment = refund_op.payment
    @order = @payment.order
  end

  def issue!
    return nil if @order.invoice_number.blank?
    return nil if @payment.duplicate_of_payment_id.present?
    return @refund_op.credit_note if @refund_op.respond_to?(:credit_note) && @refund_op.credit_note

    invoice_total = BigDecimal(@order.total.to_s)
    return nil unless invoice_total.positive?

    previously_refunded = invoiced_refunds.where.not(id: @refund_op.id).sum(:amount).to_d
    remaining = [invoice_total - previously_refunded, ZERO].max
    amount = [BigDecimal(@refund_op.amount.to_s), remaining].min
    return nil unless amount.positive?

    ratio_before = previously_refunded / invoice_total
    ratio_after = [previously_refunded + amount, invoice_total].min / invoice_total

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
      taxable_value: split.call(tax["taxable_amount"]),
      tax_amount: note_tax,
      cgst: note_cgst,
      sgst: note_sgst,
      igst: note_igst,
      supply_type: tax["supply_type"],
      place_of_supply: tax["place_of_supply"],
      lines: Array(tax["lines"]).map { |l| credit_line(l, ratio_before, ratio_after) },
      reason: @refund_op.reason
    )
  end

  private

  # Processed refunds on the invoiced (non-duplicate) payments of this order.
  def invoiced_refunds
    RefundOperation.processed.where(payment_id: @order.payments.where(duplicate_of_payment_id: nil).select(:id))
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
      "taxable_value" => portion(l["taxable_value"], ratio_before, ratio_after).to_f,
      "tax" => portion(l["tax"], ratio_before, ratio_after).to_f
    }
  end
end
