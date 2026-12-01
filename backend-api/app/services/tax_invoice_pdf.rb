# frozen_string_literal: true

require "prawn"
require "prawn/table"

# An order's GST tax invoice as a PDF (A4), with the particulars Rule 46 of the CGST Rules
# requires: the supplier's name, address and GSTIN; a serial number unique for the financial
# year and the date of issue; the recipient's name and delivery address with state and state
# code; for each item its description, HSN code, quantity and unit, value, discount, taxable
# value and tax rate; the tax amount by head (CGST and SGST, or IGST); place of supply with the
# state's name; whether tax is payable on reverse charge; and the supplier's signatory. It is
# marked "Original for Recipient" (Rule 48).
#
# Everything comes from what the order saved: the seller as it was when the invoice was issued
# (Order#invoice_seller_details) and the GST worked out at checkout (pricing_details, see
# GstCalculator), so the document never changes after it is issued. A store that isn't
# registered for GST charges none and gets a plain invoice without GST particulars.
class TaxInvoicePdf
  include EmailHelper

  class NotIssued < StandardError; end

  # DejaVu Sans (Debian/Ubuntu fonts-dejavu-core) has the rupee sign; PDF's built-in fonts don't.
  FONT_DIR = ENV.fetch("PDF_FONT_DIR", "/usr/share/fonts/truetype/dejavu")
  TIME_ZONE = "Asia/Kolkata"
  UNIT = "Nos"
  ZERO = BigDecimal("0")

  def self.filename(order)
    "Invoice-#{order.invoice_number.to_s.tr('/', '-')}.pdf"
  end

  def self.render(order)
    new(order).render
  end

  def initialize(order)
    raise NotIssued, "Order #{order.order_number} has no tax invoice yet" if order.invoice_number.blank?

    @order = order
    @seller = order.invoice_seller_details
    details = order.pricing_details.is_a?(String) ? JSON.parse(order.pricing_details) : order.pricing_details.to_h
    @tax = details["tax_details"].is_a?(Hash) ? details["tax_details"] : {}
    @registered = !@seller["gst_exempt"]
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", margin: [36, 36, 48, 36],
                              info: { Title: "#{title} #{@order.invoice_number}", Author: @seller["legal_name"], Creator: @seller["store_name"] })
    pdf.font_families.update("DejaVu" => { normal: File.join(FONT_DIR, "DejaVuSans.ttf"), bold: File.join(FONT_DIR, "DejaVuSans-Bold.ttf") })
    pdf.font("DejaVu", size: 9)

    heading(pdf)
    parties(pdf)
    items(pdf)
    totals(pdf)
    signature(pdf)
    page_numbers(pdf)
    pdf.render
  end

  private

  def title
    @registered ? "Tax Invoice" : "Invoice"
  end

  # ---- Top: seller, title and invoice particulars -----------------------------------------

  def heading(pdf)
    top = pdf.cursor
    pdf.bounding_box([0, top], width: pdf.bounds.width * 0.58) do
      pdf.text @seller["legal_name"].to_s, size: 13, style: :bold
      pdf.text "(#{@seller['store_name']})", size: 8, color: "555555" if @seller["store_name"].present? && @seller["store_name"] != @seller["legal_name"]
      pdf.move_down 3
      pdf.text @seller["address"].to_s, size: 8.5 if @seller["address"].present?
      pdf.text "GSTIN: #{@seller['gstin']}", size: 8.5, style: :bold if @seller["gstin"].present?
      pdf.text "State: #{state_with_code(@seller['state'], @seller['state_code'])}", size: 8.5 if @seller["state"].present?
      contact = [@seller["email"], @seller["phone"]].compact_blank.join("  |  ")
      pdf.text contact, size: 8.5 if contact.present?
    end
    left_bottom = pdf.cursor

    pdf.bounding_box([pdf.bounds.width * 0.6, top], width: pdf.bounds.width * 0.4) do
      pdf.text title.upcase, size: 16, style: :bold, align: :right
      pdf.text "Original for Recipient", size: 8, color: "555555", align: :right
      pdf.move_down 6
      pdf.table(particulars, width: pdf.bounds.width, cell_style: { size: 8, padding: [2, 4], borders: [] }) do |t|
        t.column(0).font_style = :bold
        t.column(1).align = :right
      end
    end

    pdf.move_cursor_to([left_bottom, pdf.cursor].min)
    pdf.move_down 10
    pdf.stroke_color "BBBBBB"
    pdf.stroke_horizontal_rule
    pdf.move_down 10
  end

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

  # Where the goods are delivered (IGST Act s.10(1)(a)): the delivery state, with its code.
  def place_of_supply
    return @tax["place_of_supply"].to_s if @tax["supply_type"] == "export"

    state = @tax["place_of_supply"].presence || address["state"]
    state_with_code(state, GstCalculator.state_code(state))
  end

  # ---- Recipient ----------------------------------------------------------------------------

  def parties(pdf)
    pdf.text "Billed and shipped to", size: 8, style: :bold, color: "555555"
    pdf.move_down 2
    lines = address_lines(@order)
    pdf.text lines.first.to_s, size: 9.5, style: :bold
    lines.drop(1).each { |line| pdf.text line, size: 8.5 }
    if address["country"].blank? || address["country"].to_s.casecmp?("IN")
      state = address["state"]
      pdf.text "State: #{state_with_code(state, GstCalculator.state_code(state))}", size: 8.5 if state.present?
    end
    pdf.move_down 12
  end

  def address
    @address ||= begin
      raw = @order.shipping_address
      hash = raw.is_a?(String) ? (JSON.parse(raw) rescue {}) : raw.to_h
      hash.to_h.stringify_keys
    end
  end

  # ---- Items ---------------------------------------------------------------------------------

  def items(pdf)
    header = if @registered
      ["#", "Description", "HSN", "Qty", "Unit price", "Discount", "Taxable value", rate_heading, "GST", "Amount"]
    else
      ["#", "Description", "HSN", "Qty", "Unit price", "Discount", "Amount"]
    end
    rows = item_rows + shipping_rows

    widths = @registered ? [16, nil, 40, 34, 52, 46, 56, 50, 46, 56] : [16, nil, 44, 40, 64, 56, 70]
    fixed = widths.compact.sum
    widths = widths.map { |w| w || (pdf.bounds.width - fixed) }

    pdf.table([header] + rows, header: true, width: pdf.bounds.width, column_widths: widths,
                                cell_style: { size: 7.5, padding: [4, 3], border_color: "CCCCCC", border_width: 0.5 }) do |t|
      t.row(0).font_style = :bold
      t.row(0).background_color = "F2F2F2"
      t.columns(2..(header.size - 1)).align = :right
      t.row(0).columns(1).align = :left
    end
    pdf.move_down 8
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
      rows << ["Total taxable value", money(@tax["taxable_amount"])]
      components = @tax["components"].is_a?(Hash) ? @tax["components"] : {}
      if components["unsplit"].present?
        rows << ["GST", money(components["unsplit"])]
      elsif @tax["supply_type"] == "intra_state"
        rows << ["CGST", money(components["cgst"])]
        rows << ["SGST", money(components["sgst"])]
      else
        rows << ["IGST", money(components["igst"])]
      end
      rows << ["Total GST", money(@order.tax)]
    end
    if @order.discount.to_d.positive?
      code = @order.coupon_code.present? ? " #{@order.coupon_code}" : ""
      rows << ["Coupon discount#{code}, deducted above", money(-@order.discount.to_d)]
    end
    rows << ["Invoice total", money(@order.total)]

    width = 230
    pdf.table(rows, position: :right, width: width, cell_style: { size: 8.5, padding: [3, 4], borders: [] }) do |t|
      t.column(1).align = :right
      t.row(-1).font_style = :bold
      t.row(-1).size = 10
      t.row(-1).borders = [:top]
      t.row(-1).border_color = "999999"
    end
    pdf.move_down 4
    pdf.text "Amount in words: #{Inr.in_words(@order.total)}", size: 8.5, style: :bold
    pdf.move_down 4
    unless @registered
      pdf.text "The supplier is not registered under GST, so no GST is charged on this invoice.", size: 8, color: "555555"
    end
    pdf.text "Prices include GST.", size: 8, color: "555555" if @registered && @tax["inclusive"] != false
  end

  # ---- Signature and page numbers ------------------------------------------------------------

  def signature(pdf)
    pdf.move_down 24
    needed = 60
    pdf.start_new_page if pdf.cursor < needed
    pdf.text "For #{@seller['legal_name']}", size: 9, style: :bold, align: :right
    pdf.move_down 22
    pdf.text "Authorised Signatory", size: 8.5, align: :right
    pdf.move_down 14
    pdf.text "This is a computer-generated invoice.", size: 7.5, color: "777777", align: :center
  end

  def page_numbers(pdf)
    pdf.number_pages "Page <page> of <total>", at: [pdf.bounds.right - 100, -18], width: 100, align: :right, size: 7, color: "777777"
  end

  # ---- Formatting ----------------------------------------------------------------------------

  def money(amount)
    Inr.format(decimal(amount))
  end

  def decimal(value)
    value.nil? ? ZERO : BigDecimal(value.to_s)
  end

  # Which GST heads the rate column shows: CGST + SGST within the seller's state, else IGST.
  def rate_heading
    case @tax["supply_type"]
    when "intra_state" then "GST rate\n(CGST + SGST)"
    when "inter_state", "export" then "IGST rate"
    else "GST rate"
    end
  end

  # 0.05 -> "5%", and within the seller's state "5%\n(2.5% + 2.5%)": CGST and SGST, half each.
  def rate_label(rate)
    return "" if rate.nil?

    percent = "#{(decimal(rate) * 100).to_s('F').sub(/\.0\z/, '')}%"
    return percent unless @tax["supply_type"] == "intra_state"

    half = "#{(decimal(rate) * 50).to_s('F').sub(/\.0\z/, '')}%"
    "#{percent}\n(#{half} + #{half})"
  end

  def state_with_code(state, code)
    return state.to_s if code.blank?

    "#{state} (#{code})"
  end

  def date(time)
    time&.in_time_zone(TIME_ZONE)&.strftime("%-d %b %Y")
  end
end
