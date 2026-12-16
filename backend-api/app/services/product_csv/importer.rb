# frozen_string_literal: true

module ProductCsv
  # Reads a product spreadsheet into the store's catalogue, all or nothing.
  #
  # - A handle the store has updates that product; a new handle creates one with that URL.
  # - Variants are matched by SKU within the product; a new SKU adds a variant. Products and
  #   variants that aren't in the file are left as they are.
  # - A column left out of the file leaves that field unchanged. A blank cell clears Description, Variant MRP,
  #   GST rate and HSN code, and keeps the current Status, Variant name and Variant active (new
  #   products start active, new variants are named "Default" and active).
  # - Variant stock is read for new variants only, unless update_stock is set: an exported file
  #   carries the stock at export time, and writing it back would undo every sale made since. The
  #   summary's stock_ignored counts the saved variants whose stock in the file differs.
  # - A category path that doesn't exist yet ("Clothing > Shirts") is created.
  # - Specifications ("Name: Value" per line) replace the product's list; a blank cell clears it.
  #
  # The whole file runs in one transaction, so #preview reports exactly what #import! would do
  # (every error by spreadsheet row, and what would change) and then rolls back. #import! commits
  # only when no row has an error.
  class Importer
    MAX_BYTES = 5.megabytes
    MAX_ROWS = 5_000
    # Errors returned to the admin; the count covers them all.
    MAX_REPORTED_ERRORS = 100

    REQUIRED_HEADERS = [HANDLE, VARIANT_SKU].freeze
    # Lines searched for the column names (see #parse).
    HEADER_SEARCH_LINES = 5
    HANDLE_FORMAT = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
    PRICE_FORMAT = /\A\d+(?:\.\d{1,2})?\z/
    STOCK_FORMAT = /\A\d+\z/
    VARIANT_CELLS = [VARIANT_NAME, VARIANT_SKU, VARIANT_PRICE, VARIANT_MRP, VARIANT_STOCK, VARIANT_ACTIVE].freeze
    BOOLEANS = { "true" => true, "yes" => true, "y" => true, "1" => true, "false" => false, "no" => false, "n" => false, "0" => false }.freeze

    RowError = Struct.new(:row, :message) do
      def as_json(*) = { row: row, message: message }
    end

    class Result
      attr_reader :errors, :summary

      def initialize(errors:, summary:)
        @errors = errors
        @summary = summary
      end

      def ok? = errors.empty?

      def as_json(*)
        { ok: ok?, summary: summary, error_count: errors.size, errors: errors.first(MAX_REPORTED_ERRORS).map(&:as_json) }
      end
    end

    # file: an uploaded file (ActionDispatch::Http::UploadedFile) or anything with #read and #size.
    def initialize(store:, actor:, file:, update_stock: false)
      @store = store
      @actor = actor
      @file = file
      @update_stock = update_stock
    end

    def preview = run(commit: false)

    def import! = run(commit: true)

    private

    def run(commit:)
      @errors = []
      @summary = Hash.new(0)
      @sku_rows = {}
      rows = parse
      return result if rows.nil?

      Product.transaction do
        @categories = Category.where(org_id: @store.id).to_a
        existing = Product.where(org_id: @store.id, slug: rows.filter_map(&:handle).uniq).includes(:variants, :product_attributes).index_by(&:slug)
        rows.reject(&:handle).each { |row| add_error(row.number, "Handle is empty. Every row needs the product's handle.") }
        rows.select(&:handle).group_by(&:handle).each { |handle, product_rows| import_product(existing[handle], handle, product_rows) }

        if @errors.empty? && commit
          ActivityEvent.record!(action: "products.imported", actor: @actor, subject: @store, store: @store, metadata: summary)
        else
          raise ActiveRecord::Rollback
        end
      end
      result
    end

    def result
      Result.new(errors: @errors.sort_by { |e| e.row.to_i }, summary: summary)
    end

    # The counts without the counting hash's default of 0.
    def summary
      {}.merge(@summary)
    end

    def add_error(row, message)
      @errors << RowError.new(row, message)
    end

    # ---- Reading the file --------------------------------------------------------------------

    Row = Struct.new(:number, :cells) do
      # nil: the column isn't in the file; "": the cell is blank.
      def [](header) = cells.key?(header) ? cells[header] : nil
      def column?(header) = cells.key?(header)

      def handle
        value = cells[HANDLE]
        value.presence&.downcase
      end
    end

    def parse
      return file_error("The file is larger than #{MAX_BYTES / 1.megabyte} MB. Split it into smaller files.") if @file.size > MAX_BYTES

      text = @file.read.to_s.dup.force_encoding(Encoding::UTF_8).delete_prefix(BOM)
      return file_error("The file isn't UTF-8 text. In your spreadsheet, save it as \"CSV UTF-8\".") unless text.valid_encoding?

      lines = CSV.parse(text, skip_blanks: true)
      # The column names are usually the first line, but a spreadsheet may put a title above them
      # (Apple Numbers writes the table's name there), so the first few lines are searched.
      header_index = lines.first(HEADER_SEARCH_LINES).index { |cells| (REQUIRED_HEADERS - cells.map { |cell| canonical_header(cell) }).empty? }
      if header_index.nil?
        missing = REQUIRED_HEADERS - Array(lines.first).map { |cell| canonical_header(cell) }
        return file_error("The file has no #{missing.join(' or ')} column. Start from an exported file to get the right columns.")
      end

      header_cells = lines[header_index].map { |cell| canonical_header(cell) }
      headers = header_cells.compact_blank
      duplicated = headers.tally.select { |header, count| count > 1 && HEADERS.include?(header) }.keys
      return file_error("The #{duplicated.join(', ')} column appears more than once.") if duplicated.any?

      rows = lines.drop(header_index + 1).each.with_index.filter_map do |values, index|
        # A line shorter than the header leaves the missing columns out, not blank: blank clears a field.
        record = header_cells.first(values.size).zip(values).to_h
        cells = IMPORTED_HEADERS.each_with_object({}) { |header, hash| hash[header] = clean(record[header]) if headers.include?(header) && record.key?(header) }
        Row.new(header_index + index + 2, cells) unless cells.values.all?(&:blank?)
      end
      return file_error("The file has no products.") if rows.empty?
      return file_error("The file has #{rows.size} rows; the limit is #{MAX_ROWS}. Split it into smaller files.") if rows.size > MAX_ROWS

      rows
    rescue CSV::MalformedCSVError => e
      file_error("The file couldn't be read as CSV: #{e.message}")
    end

    def file_error(message)
      add_error(nil, message)
      nil
    end

    def canonical_header(header)
      name = header.to_s.strip
      HEADERS.find { |known| known.casecmp?(name) } || name
    end

    def clean(value)
      ProductCsv.unescape_formula(value.to_s.strip)
    end

    # ---- Products ----------------------------------------------------------------------------

    def import_product(product, handle, rows)
      first = rows.first
      unless handle.match?(HANDLE_FORMAT)
        return add_error(first.number, "Handle \"#{handle}\" can only have lowercase letters, numbers and single hyphens, like linen-shirt.")
      end

      creating = product.nil?
      product ||= Product.new(org_id: @store.id, slug: handle, status: "active")
      errors_before = @errors.size
      assign_product(product, first, creating)
      variant_rows = assign_variants(product, rows, creating)
      return if @errors.size > errors_before

      changed = product.changed? || product.variants.any?(&:changed?) ||
                product.product_attributes.any? { |a| a.new_record? || a.changed? || a.marked_for_destruction? }
      save_product(product, first, variant_rows)
      return if @errors.size > errors_before

      count_product(creating, changed, variant_rows)
    end

    def assign_product(product, row, creating)
      if row.column?(TITLE)
        row[TITLE].blank? ? add_error(row.number, "Title is empty.") : product.name = row[TITLE]
      elsif creating
        add_error(row.number, "Title is needed for a new product.")
      end

      product.description = row[DESCRIPTION].presence if row.column?(DESCRIPTION)
      assign_category(product, row, creating)
      assign_status(product, row)
      assign_gst_rate(product, row) if row.column?(GST_RATE)
      product.hsn_code = row[HSN_CODE].presence if row.column?(HSN_CODE)
      assign_specifications(product, row) if row.column?(SPECIFICATIONS)
    end

    # The cell's list replaces the product's: names already there keep their row (and get the new
    # value), the rest are removed, new names are added. The model checks the count and repeats.
    def assign_specifications(product, row)
      wanted = row[SPECIFICATIONS].to_s.lines.map(&:strip).reject(&:empty?).filter_map do |line|
        name, separator, value = line.partition(SPECIFICATION_SEPARATOR)
        if separator.empty? || name.strip.empty? || value.strip.empty?
          add_error(row.number, "Specification \"#{line}\" should be a name and a value, like Warranty: 1 year.")
          next
        end
        [name.squish, value.squish]
      end

      existing = product.product_attributes.index_by { |a| a.key.downcase }
      wanted.each do |name, value|
        attribute = existing.delete(name.downcase) || product.product_attributes.build
        assign_specification(attribute, name, value, row)
      end
      existing.each_value(&:mark_for_destruction)
    end

    # A name that is one of the store's fields makes the value that field's, and it has to fit.
    # An ordinary specification that doesn't fit, unchanged since it was exported, stays ordinary.
    def assign_specification(attribute, name, value, row)
      field = product_fields[name.downcase]
      stored = field&.stored_value(value)
      unchanged = attribute.persisted? && attribute.product_field_id.nil? && attribute.value == value

      if field && !stored && !unchanged
        return add_error(row.number, "Specification \"#{name}: #{value}\": #{field.label} #{field.requirement}.")
      end

      attribute.assign_attributes(key: name, value: stored || value)
      attribute.product_field = field if stored
    end

    def product_fields
      @product_fields ||= ProductField.where(org_id: @store.id).index_by { |field| field.label.downcase }
    end

    def assign_category(product, row, creating)
      if row.column?(CATEGORY)
        return add_error(row.number, "Category is empty.") if row[CATEGORY].blank?

        category = find_or_create_category(row[CATEGORY], row.number)
        product.category = category if category
      elsif creating
        add_error(row.number, "Category is needed for a new product.")
      end
    end

    def assign_status(product, row)
      return if row[STATUS].blank?

      status = row[STATUS].downcase
      return add_error(row.number, "Status \"#{row[STATUS]}\" isn't one of #{Product::STATUSES.join(', ')}.") unless Product::STATUSES.include?(status)

      product.status = status
    end

    # "18" or "18%" -> 0.18; blank uses the store's default rate. The model checks it's an official rate.
    def assign_gst_rate(product, row)
      value = row[GST_RATE].delete_suffix("%").strip
      return product.gst_rate = nil if value.empty?
      return add_error(row.number, "GST rate \"#{row[GST_RATE]}\" isn't a number. Write it as a percentage, like 18.") unless value.match?(/\A\d+(?:\.\d+)?\z/)

      product.gst_rate = BigDecimal(value) / 100
    end

    # "Clothing > Shirts": each level is matched by name (ignoring case) under the one before it,
    # and created when the store doesn't have it.
    def find_or_create_category(path, row_number)
      names = path.split(">").map(&:strip)
      if names.any?(&:empty?)
        add_error(row_number, "Category \"#{path}\" has an empty level. Write it like Kitchen > Knives.")
        return nil
      end

      names.reduce(nil) do |parent, name|
        @categories.find { |c| c.parent_id == parent&.id && c.name.casecmp?(name) } || create_category(name, parent, row_number) || break
      end
    end

    def create_category(name, parent, row_number)
      category = Category.new(org_id: @store.id, name: name, parent: parent)
      unless category.save
        add_error(row_number, "Category \"#{name}\" couldn't be created: #{category.errors.full_messages.to_sentence}.")
        return nil
      end

      @categories << category
      @summary[:categories_created] += 1
      category
    end

    # ---- Variants ----------------------------------------------------------------------------

    # Returns [[variant, row, new?], ...] for the rows that make a variant.
    def assign_variants(product, rows, creating)
      # A product with no variants yet (a draft) is exported as one row with those cells empty.
      return [] if rows.one? && VARIANT_CELLS.all? { |header| rows.first[header].blank? }

      rows.filter_map do |row|
        sku = row[VARIANT_SKU]
        if sku.blank?
          add_error(row.number, "Variant SKU is empty.")
          next
        end
        if @sku_rows[sku]
          add_error(row.number, "SKU \"#{sku}\" is already on row #{@sku_rows[sku]}.")
          next
        end

        @sku_rows[sku] = row.number
        variant = creating ? nil : product.variants.find { |v| v.sku == sku }
        new_variant = variant.nil?
        variant ||= product.variants.build(sku: sku, name: "Default", is_active: true)
        assign_variant(variant, row, new_variant)
        [variant, row, new_variant]
      end
    end

    def assign_variant(variant, row, new_variant)
      variant.name = row[VARIANT_NAME] if row[VARIANT_NAME].present?
      assign_price(variant, row, new_variant)
      assign_mrp(variant, row)
      assign_stock(variant, row, new_variant)
      assign_active(variant, row)
    end

    # "1299", "1,299.50" or "₹1,299" -> 1299.50.
    def assign_price(variant, row, new_variant)
      return add_error(row.number, "Variant price is needed for a new variant.") if new_variant && row[VARIANT_PRICE].blank?
      return unless row.column?(VARIANT_PRICE)
      return add_error(row.number, "Variant price is empty.") if row[VARIANT_PRICE].blank?

      value = row[VARIANT_PRICE].delete("₹, ")
      return add_error(row.number, "Variant price \"#{row[VARIANT_PRICE]}\" isn't a price. Write it like 1299 or 1299.50.") unless value.match?(PRICE_FORMAT)

      variant.price = BigDecimal(value)
    end

    # Optional: a blank cell clears it, a column left out leaves it as it is.
    def assign_mrp(variant, row)
      return unless row.column?(VARIANT_MRP)
      return variant.mrp = nil if row[VARIANT_MRP].blank?

      value = row[VARIANT_MRP].delete("₹, ")
      return add_error(row.number, "Variant MRP \"#{row[VARIANT_MRP]}\" isn't a price. Write it like 1499 or 1499.50, or leave it empty.") unless value.match?(PRICE_FORMAT)

      variant.mrp = BigDecimal(value)
    end

    def assign_stock(variant, row, new_variant)
      return add_error(row.number, "Variant stock is needed for a new variant.") if new_variant && row[VARIANT_STOCK].blank?
      return unless row.column?(VARIANT_STOCK)
      return count_ignored_stock(variant, row) unless new_variant || @update_stock

      return add_error(row.number, "Variant stock is empty.") if row[VARIANT_STOCK].blank?
      return add_error(row.number, "Variant stock \"#{row[VARIANT_STOCK]}\" must be a whole number, 0 or more.") unless row[VARIANT_STOCK].match?(STOCK_FORMAT)

      variant.stock = row[VARIANT_STOCK].to_i
    end

    def count_ignored_stock(variant, row)
      @summary[:stock_ignored] += 1 if row[VARIANT_STOCK].to_s.match?(STOCK_FORMAT) && row[VARIANT_STOCK].to_i != variant.stock
    end

    def assign_active(variant, row)
      return if row[VARIANT_ACTIVE].blank?

      value = BOOLEANS[row[VARIANT_ACTIVE].downcase]
      return add_error(row.number, "Variant active \"#{row[VARIANT_ACTIVE]}\" should be TRUE or FALSE.") if value.nil?

      variant.is_active = value
    end

    # ---- Saving ------------------------------------------------------------------------------

    # In a savepoint, so a database error on one product can be reported without aborting the rest.
    def save_product(product, first, variant_rows)
      saved = Product.transaction(requires_new: true) { product.save || raise(ActiveRecord::Rollback) }
      report_invalid(product, first, variant_rows) unless saved
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::StatementInvalid => e
      # What the database said (table, index and column names) goes to the log, not to the person
      # who uploaded the file.
      Rails.logger.warn("[ProductCsv::Importer] row #{first.number}: #{e.cause&.message || e.message}")
      add_error(first.number, e.is_a?(ActiveRecord::RecordNotUnique) ? "Couldn't be saved: it clashes with a product or SKU that already exists" : "Couldn't be saved")
    end

    def report_invalid(product, first, variant_rows)
      product.errors.each do |error|
        next if error.attribute.to_s.start_with?("variants")

        add_error(first.number, error.full_message)
      end
      variant_rows.each do |variant, row, _new|
        variant.errors.each do |error|
          message = error.attribute == :sku && error.type == :taken ? "SKU \"#{variant.sku}\" is already used by another product." : "Variant #{error.full_message.downcase_first}"
          add_error(row.number, message)
        end
      end
    end

    def count_product(creating, changed, variant_rows)
      @summary[creating ? :products_created : (changed ? :products_updated : :products_unchanged)] += 1
      variant_rows.each do |variant, _row, new_variant|
        if new_variant
          @summary[:variants_created] += 1
        elsif variant.saved_changes?
          @summary[:variants_updated] += 1
        end
      end
    end
  end
end
