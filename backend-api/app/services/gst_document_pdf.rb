# frozen_string_literal: true

require "prawn"
require "prawn/table"

# The layout shared by an order's GST documents (TaxInvoicePdf, CreditNotePdf), A4: the
# supplier's name, address, GSTIN and state at the top left; the document's name and particulars
# at the top right; the recipient with delivery address and state code; the document's own body;
# then the supplier's signatory and page numbers. Each is marked "Original for Recipient".
#
# The supplier is as saved when the order's invoice was issued (Order#invoice_seller_details), so
# a document never changes after it is issued. A store not registered for GST gets no GST
# particulars.
class GstDocumentPdf
  include EmailHelper

  # DejaVu Sans (Debian/Ubuntu fonts-dejavu-core) has the rupee sign; PDF's built-in fonts don't.
  FONT_DIR = ENV.fetch("PDF_FONT_DIR", "/usr/share/fonts/truetype/dejavu")
  TIME_ZONE = "Asia/Kolkata"
  ZERO = BigDecimal("0")

  def initialize(order)
    @order = order
    @seller = order.invoice_seller_details
    @registered = !@seller["gst_exempt"]
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", margin: [36, 36, 48, 36],
                              info: { Title: "#{title} #{document_number}", Author: @seller["legal_name"], Creator: @seller["store_name"] })
    pdf.font_families.update("DejaVu" => { normal: File.join(FONT_DIR, "DejaVuSans.ttf"), bold: File.join(FONT_DIR, "DejaVuSans-Bold.ttf") })
    pdf.font("DejaVu", size: 9)

    heading(pdf)
    parties(pdf)
    body(pdf)
    signature(pdf)
    page_numbers(pdf)
    pdf.render
  end

  private

  # ---- What each document provides -----------------------------------------------------------

  # title, document_number, particulars (rows for the top right), supply_type (as GstCalculator
  # records it), place_of_supply_value (the recorded state, or country for an export), document_noun
  # ("invoice"), body(pdf).

  # ---- Top: supplier, document name and particulars ------------------------------------------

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

  # Where the goods are delivered (IGST Act s.10(1)(a)): the delivery state, with its code.
  def place_of_supply
    return place_of_supply_value.to_s if supply_type == "export"

    state = place_of_supply_value.presence || address["state"]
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

  # ---- Tables ---------------------------------------------------------------------------------

  # widths: one per column; nil takes the rest of the page (the description).
  def lines_table(pdf, header, rows, widths)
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

  # Right-aligned totals; the last row is the document's total.
  def totals_table(pdf, rows)
    pdf.table(rows, position: :right, width: 230, cell_style: { size: 8.5, padding: [3, 4], borders: [] }) do |t|
      t.column(1).align = :right
      t.row(-1).font_style = :bold
      t.row(-1).size = 10
      t.row(-1).borders = [:top]
      t.row(-1).border_color = "999999"
    end
    pdf.move_down 4
  end

  # CGST and SGST within the supplier's state, IGST otherwise; GST alone when the split is unknown.
  def tax_head_rows(cgst:, sgst:, igst:, unsplit: nil)
    if unsplit.present? && decimal(unsplit).positive?
      [["GST", money(unsplit)]]
    elsif supply_type == "intra_state"
      [["CGST", money(cgst)], ["SGST", money(sgst)]]
    else
      [["IGST", money(igst)]]
    end
  end

  # ---- Signature and page numbers ------------------------------------------------------------

  def signature(pdf)
    pdf.move_down 24
    pdf.start_new_page if pdf.cursor < 60
    pdf.text "For #{@seller['legal_name']}", size: 9, style: :bold, align: :right
    pdf.move_down 22
    pdf.text "Authorised Signatory", size: 8.5, align: :right
    pdf.move_down 14
    pdf.text "This is a computer-generated #{document_noun}.", size: 7.5, color: "777777", align: :center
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

  # Which GST heads the rate column shows: CGST + SGST within the supplier's state, else IGST.
  def rate_heading
    case supply_type
    when "intra_state" then "GST rate\n(CGST + SGST)"
    when "inter_state", "export" then "IGST rate"
    else "GST rate"
    end
  end

  # 0.05 -> "5%", and within the supplier's state "5%\n(2.5% + 2.5%)": CGST and SGST, half each.
  def rate_label(rate)
    return "" if rate.nil?

    percent = "#{(decimal(rate) * 100).to_s('F').sub(/\.0\z/, '')}%"
    return percent unless supply_type == "intra_state"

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
