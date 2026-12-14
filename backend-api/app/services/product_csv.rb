# frozen_string_literal: true

require "csv"

# The product spreadsheet (Admin › Products › Export / Import). One row per variant, grouped by
# the product's handle (its URL slug), as in Shopify's product CSV: the product's own columns are
# read from the first row of each handle, later rows of that handle only add variants.
# ProductCsv::Exporter writes it; ProductCsv::Importer reads it back.
module ProductCsv
  HANDLE = "Handle"
  TITLE = "Title"
  DESCRIPTION = "Description"
  CATEGORY = "Category"
  STATUS = "Status"
  GST_RATE = "GST rate (%)"
  HSN_CODE = "HSN code"
  VARIANT_NAME = "Variant name"
  VARIANT_SKU = "Variant SKU"
  VARIANT_PRICE = "Variant price"
  VARIANT_MRP = "Variant MRP"
  VARIANT_STOCK = "Variant stock"
  VARIANT_ACTIVE = "Variant active"
  # One "Name: Value" per line, e.g. "Material: Cotton".
  SPECIFICATIONS = "Specifications"
  IMAGE_LINKS = "Image links"

  HEADERS = [HANDLE, TITLE, DESCRIPTION, CATEGORY, STATUS, GST_RATE, HSN_CODE, VARIANT_NAME, VARIANT_SKU,
             VARIANT_PRICE, VARIANT_MRP, VARIANT_STOCK, VARIANT_ACTIVE, SPECIFICATIONS, IMAGE_LINKS,].freeze
  # Image links are exported for reference; images are added in the admin, not imported.
  IMPORTED_HEADERS = (HEADERS - [IMAGE_LINKS]).freeze

  # "Material: Cotton": a specification's name and value in the Specifications column.
  SPECIFICATION_SEPARATOR = ":"

  # "Clothing > Shirts": a category under its parent.
  CATEGORY_SEPARATOR = " > "
  # A spreadsheet's byte-order mark, so Excel reads the file as UTF-8 (₹, non-English names).
  BOM = "\uFEFF"

  # Cells starting with these are run as formulas by spreadsheet programs (CSV injection, OWASP):
  # exported with a leading apostrophe, which the importer removes again.
  FORMULA_TRIGGERS = ["=", "+", "-", "@", "\t", "\r", "\n", "＝", "＋", "－", "＠"].freeze

  def self.escape_formula(value)
    return nil if value.nil?

    text = value.to_s
    formula?(text) ? "'#{text}" : text
  end

  def self.unescape_formula(text)
    text.start_with?("'") && formula?(text[1..]) ? text[1..] : text
  end

  # A spreadsheet may trim leading spaces before reading a cell, so they don't make a formula safe.
  def self.formula?(text)
    text.sub(/\A +/, "").start_with?(*FORMULA_TRIGGERS)
  end
  private_class_method :formula?
end
