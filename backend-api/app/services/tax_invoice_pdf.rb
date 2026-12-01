# frozen_string_literal: true

# An order's GST tax invoice as a PDF, with the particulars Rule 46 of the CGST Rules requires:
# the supplier's name, address and GSTIN; a serial number unique for the financial year and the
# date of issue; the recipient's name and delivery address with state and state code; for each
# item its description, HSN code, quantity and unit, value, discount, taxable value and tax rate;
# the tax amount by head (CGST and SGST, or IGST); place of supply with the state's name; whether
# tax is payable on reverse charge; and the supplier's signatory. Layout: GstDocumentPdf.
#
# Amounts are the GST worked out at checkout (pricing_details, see GstCalculator). A store that
# isn't registered for GST charges none and gets a plain invoice without GST particulars.
class TaxInvoicePdf < GstDocumentPdf
  class NotIssued < StandardError; end

  UNIT = "Nos"

  def self.filename(order)
    "Invoice-#{order.invoice_number.to_s.tr('/', '-')}.pdf"
  end

  def self.render(order)
    new(order).render
  end

  def initialize(order)
    raise NotIssued, "Order #{order.order_number} has no tax invoice yet" if order.invoice_number.blank?

    super
    details = order.pricing_details.is_a?(String) ? JSON.parse(order.pricing_details) : order.pricing_details.to_h
    @tax = details["tax_details"].is_a?(Hash) ? details["tax_details"] : {}
  end

  private

  def title
    @registered ? "Tax Invoice" : "Invoice"
  end

  def document_number = @order.invoice_number
  def document_noun = "invoice"
  def supply_type = @tax["supply_type"]
  def place_of_supply_value = @tax["place_of_supply"]

  def particulars
    rows = [
      ["Invoice no.", @order.invoice_number],
      ["Invoice date", date(@order.invoiced_at)],
      ["Order no.", @order.order_number],
      ["Order date", date(@order.created_at)],
    ]
    if @registered
      rows << ["Place of supply", place_of_supply]
      rows << ["Reverse charge", "No"]
    end
    rows << ["Payment", @order.cash_on_delivery? ? "Cash on delivery" : "Paid online"]
  end

  def body(pdf)
    items(pdf)
    totals(pdf)
  end

  # ---- Items ---------------------------------------------------------------------------------

  def items(pdf)
    if @registered
      lines_table(pdf, ["#", "Description", "HSN", "Qty", "Unit price", "Discount", "Taxable value", rate_heading, "GST", "Amount"],
                  item_rows + shipping_rows, [16, nil, 40, 34, 52, 46, 56, 50, 46, 56])
    else
      lines_table(pdf, ["#", "Description", "HSN", "Qty", "Unit price", "Discount", "Amount"],
                  item_rows + shipping_rows, [16, nil, 44, 40, 64, 56, 70])
    end
  end

  def item_rows
    @order.order_items.includes(:product_variant).sort_by(&:id).each_with_index.map do |item, index|
      line = tax_line_for(item)
      gross = line ? decimal(line["gross"]) : item.total.to_d
      discount = line ? decimal(line["discount"]) : ZERO
      taxable = line ? decimal(line["taxable_value"]) : gross - discount
      tax = line ? decimal(line["tax"]) : ZERO
      rate = line&.dig("rate") || item.gst_rate
      hsn = item.hsn_code.presence || line&.dig("hsn_code")
      amount = taxable + tax

      row = [(index + 1).to_s, item_label(item), hsn.to_s, "#{item.quantity} #{UNIT}", money(item.price), money(discount)]
      row + (@registered ? [money(taxable), rate_label(rate), money(tax), money(amount)] : [money(amount)])
    end
  end

  # The GST worked out for this item at checkout. Lines are keyed by variant (or product); one
  # that doesn't match any key falls back to the next unused line.
  def tax_line_for(item)
    @remaining_lines ||= Array(@tax["lines"]).dup
    key = (item.product_variant_id || item.product_id).to_s
    found = @remaining_lines.index { |l| l["key"].to_s == key } || (@remaining_lines.empty? ? nil : 0)
    found && @remaining_lines.delete_at(found)
  end

  def shipping_rows
    shipping = @tax["shipping"].is_a?(Hash) ? @tax["shipping"] : {}
    fee = @order.shipping_fee.to_d
    return [] unless fee.positive?

    taxable = decimal(shipping["taxable_value"] || fee)
    tax = decimal(shipping["tax"])
    rate = shipping["method"] == "proportional" ? "As items" : rate_label(shipping["rate"])
    row = ["", "Shipping charges", "", "", "", ""]
    [@registered ? row + [money(taxable), rate, money(tax), money(taxable + tax)] : row + [money(fee)]]
  end

  # ---- Totals --------------------------------------------------------------------------------

  def totals(pdf)
    rows = []
    if @registered
      components = @tax["components"].is_a?(Hash) ? @tax["components"] : {}
      rows << ["Total taxable value", money(@tax["taxable_amount"])]
      rows.concat(tax_head_rows(cgst: components["cgst"], sgst: components["sgst"], igst: components["igst"], unsplit: components["unsplit"]))
      rows << ["Total GST", money(@order.tax)]
    end
    if @order.discount.to_d.positive?
      code = @order.coupon_code.present? ? " #{@order.coupon_code}" : ""
      rows << ["Coupon discount#{code}, deducted above", money(-@order.discount.to_d)]
    end
    rows << ["Invoice total", money(@order.total)]

    totals_table(pdf, rows)
    pdf.text "Amount in words: #{Inr.in_words(@order.total)}", size: 8.5, style: :bold
    pdf.move_down 4
    pdf.text "The supplier is not registered under GST, so no GST is charged on this invoice.", size: 8, color: "555555" unless @registered
    pdf.text "Prices include GST.", size: 8, color: "555555" if @registered && @tax["inclusive"] != false
  end
end
