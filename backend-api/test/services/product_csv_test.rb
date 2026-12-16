# frozen_string_literal: true

require "test_helper"

class ProductCsvTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @owner = users(:admin)
    @tee = products(:tshirt)
  end

  def csv_file(rows, headers: ProductCsv::IMPORTED_HEADERS)
    text = CSV.generate do |csv|
      csv << headers
      rows.each { |row| csv << headers.map { |header| row[header] } }
    end
    upload(text)
  end

  def upload(text)
    Rack::Test::UploadedFile.new(StringIO.new(text), "text/csv", original_filename: "products.csv")
  end

  def importer(file, update_stock: false)
    ProductCsv::Importer.new(store: @store, actor: @owner, file: file, update_stock: update_stock)
  end

  def new_product_row(overrides = {})
    { "Handle" => "linen-shirt", "Title" => "Linen Shirt", "Category" => "Clothing > Shirts", "Status" => "active",
      "GST rate (%)" => "5", "HSN code" => "6205", "Variant name" => "Small", "Variant SKU" => "LIN-S",
      "Variant price" => "1,299.50", "Variant stock" => "10", "Variant active" => "TRUE", }.merge(overrides)
  end

  def messages(result)
    result.errors.map { |e| [e.row, e.message] }
  end

  test "a database error on a row is reported without what the database said" do
    secret = 'PG::UniqueViolation: ERROR: duplicate key value violates unique constraint "index_products_on_org_id_and_secret_name"'
    real_transaction = Product.method(:transaction)
    # The savepoint a row is saved in fails; the import's own transaction is left alone.
    fake_transaction = lambda do |**options, &block|
      raise ActiveRecord::RecordNotUnique, secret if options[:requires_new]

      real_transaction.call(**options, &block)
    end
    result = Product.stub(:transaction, fake_transaction) { importer(csv_file([new_product_row])).import! }

    assert_equal [[2, "Couldn't be saved: it clashes with a product or SKU that already exists"]], messages(result)
  end

  def material_field
    ProductField.create!(organization: @store, label: "Material", kind: "pick_list", choices: %w[Cotton Linen])
  end

  def tee_specs(text)
    importer(csv_file([{ "Handle" => "classic-tee", "Specifications" => text, "Variant SKU" => "TEE-M" }],
                      headers: ["Handle", "Specifications", "Variant SKU"])).import!
  end

  def stored_specs
    @tee.reload.product_attributes.map { |row| [row.key, row.value, row.product_field_id] }
  end

  test "a specification named like a field becomes its value, in the field's spelling" do
    material = material_field
    @tee.product_attributes.destroy_all

    result = tee_specs("material: linen\nMade in: Sheffield")

    assert result.ok?, messages(result).inspect
    assert_equal [["Material", "Linen", material.id], ["Made in", "Sheffield", nil]], stored_specs
  end

  test "a new or changed value that doesn't fit its field is a row error, and nothing is saved" do
    material_field
    @tee.product_attributes.destroy_all

    result = tee_specs("Material: Silk")

    assert_equal [[2, "Specification \"Material: Silk\": Material must be one of: Cotton, Linen."]], messages(result)
    assert_empty stored_specs
  end

  test "an ordinary specification that doesn't fit a field survives an export and import" do
    @tee.product_attributes.destroy_all
    ProductAttribute.create!(product: @tee, key: "material", value: "Silk")
    material = material_field

    result = importer(upload(ProductCsv::Exporter.new(@store).to_csv)).import!

    assert result.ok?, messages(result).inspect
    assert_nil result.summary[:products_updated]
    assert_equal [["material", "Silk", nil]], stored_specs
    assert_equal 0, material.product_attributes.count
  end

  test "an ordinary specification that fits a field is linked to it on import" do
    @tee.product_attributes.destroy_all
    ProductAttribute.create!(product: @tee, key: "material", value: "cotton")
    material = material_field

    result = importer(upload(ProductCsv::Exporter.new(@store).to_csv)).import!

    assert result.ok?, messages(result).inspect
    assert_equal 1, result.summary[:products_updated]
    assert_equal [["Material", "Cotton", material.id]], stored_specs
  end

  test "an exported file imports back without changing anything" do
    @tee.update!(gst_rate: BigDecimal("0.05"), hsn_code: "6109")
    csv = ProductCsv::Exporter.new(@store).to_csv
    assert csv.start_with?(ProductCsv::BOM)

    result = importer(upload(csv)).import!

    assert result.ok?, messages(result).inspect
    assert_equal Product.where(org_id: @store.id).count, result.summary[:products_unchanged]
    assert_nil result.summary[:products_updated]
    assert_nil result.summary[:variants_updated]
  end

  test "a product with several variants exports and imports back unchanged" do
    @tee.variants.create!(name: "Large", sku: "TEE-L", price: 31, stock: 4)
    result = importer(upload(ProductCsv::Exporter.new(@store).to_csv)).preview

    assert result.ok?, messages(result).inspect
  end

  test "the export has one row per variant, the handle on each, and product columns on the first row only" do
    @tee.variants.create!(name: "Large", sku: "TEE-L", price: 31, stock: 0, is_active: false)
    rows = CSV.parse(ProductCsv::Exporter.new(@store).to_csv.delete_prefix(ProductCsv::BOM), headers: true)
    tee_rows = rows.select { |row| row["Variant SKU"].start_with?("TEE-") }

    assert_equal ProductCsv::HEADERS, rows.headers
    assert_equal ["classic-tee", "classic-tee"], tee_rows.pluck("Handle")
    assert_equal [@tee.name, nil], tee_rows.pluck("Title")
    assert_equal %w[TEE-M TEE-L], tee_rows.pluck("Variant SKU")
    assert_equal %w[29.99 31.00], tee_rows.pluck("Variant price")
    assert_equal %w[TRUE FALSE], tee_rows.pluck("Variant active")
    assert_equal "Clothing", tee_rows.first["Category"]
  end

  test "cells a spreadsheet would run as a formula are exported with an apostrophe and imported without it" do
    @tee.update!(name: "=HYPERLINK(\"http://evil.example\")")
    csv = ProductCsv::Exporter.new(@store).to_csv
    assert_includes csv, "'=HYPERLINK"

    @tee.update!(name: "Classic Tee")
    assert importer(upload(csv)).import!.ok?
    assert_equal "=HYPERLINK(\"http://evil.example\")", @tee.reload.name
  end

  test "a new handle creates the product, its variants and any missing categories" do
    file = csv_file([new_product_row, new_product_row("Title" => "", "Category" => "", "Variant name" => "Medium", "Variant SKU" => "LIN-M", "Variant price" => "₹1,349", "Variant stock" => "4")])

    result = importer(file).import!

    assert result.ok?, messages(result).inspect
    product = Product.find_by!(org_id: @store.id, slug: "linen-shirt")
    assert_equal ["Linen Shirt", "active", BigDecimal("0.05"), "6205"], [product.name, product.status, product.gst_rate, product.hsn_code]
    assert_equal ["Shirts", "Clothing"], [product.category.name, product.category.parent&.name]
    assert_equal categories(:clothing), product.category.parent
    assert_equal [["Small", "LIN-S", BigDecimal("1299.5"), 10], ["Medium", "LIN-M", BigDecimal("1349"), 4]],
                 product.variants.order(:id).pluck(:name, :sku, :price, :stock)
    assert_equal({ products_created: 1, variants_created: 2, categories_created: 1 }, result.summary)

    event = ActivityEvent.order(:id).last
    assert_equal ["products.imported", @owner.id], [event.action, event.actor_id]
  end

  test "a known handle updates that product: listed SKUs change, new SKUs are added, the rest stay" do
    @tee.variants.create!(name: "Large", sku: "TEE-L", price: 31, stock: 5)
    file = csv_file([
      { "Handle" => "Classic-Tee", "Variant SKU" => "TEE-M", "Variant price" => "35", "Variant stock" => "7" },
      { "Handle" => "classic-tee", "Variant SKU" => "TEE-XL", "Variant name" => "XL", "Variant price" => "39", "Variant stock" => "2" },
    ], headers: ["Handle", "Variant name", "Variant SKU", "Variant price", "Variant stock"])

    result = importer(file, update_stock: true).import!

    assert result.ok?, messages(result).inspect
    assert_equal({ products_updated: 1, variants_updated: 1, variants_created: 1 }, result.summary)
    variants = @tee.reload.variants.index_by(&:sku)
    assert_equal [BigDecimal("35"), 7, "Medium"], [variants["TEE-M"].price, variants["TEE-M"].stock, variants["TEE-M"].name]
    assert_equal [BigDecimal("31"), 5], [variants["TEE-L"].price, variants["TEE-L"].stock]
    assert_equal "XL", variants["TEE-XL"].name
    assert_equal ["Classic Tee", "A comfortable classic cotton t-shirt", "active"], [@tee.name, @tee.description, @tee.status]
  end

  test "blank cells clear description, GST rate and HSN code but keep status" do
    @tee.update!(gst_rate: BigDecimal("0.18"), hsn_code: "6109", status: "draft")
    file = csv_file([{ "Handle" => "classic-tee", "Title" => "Classic Tee", "Category" => "Clothing", "Variant SKU" => "TEE-M",
                       "Variant price" => "29.99", "Variant stock" => "50", }])

    assert importer(file).import!.ok?
    @tee.reload
    assert_equal [nil, nil, nil, "draft"], [@tee.description, @tee.gst_rate, @tee.hsn_code, @tee.status]
  end

  test "a preview reports what would change and saves nothing" do
    result = importer(csv_file([new_product_row])).preview

    assert result.ok?
    assert_equal({ products_created: 1, variants_created: 1, categories_created: 1 }, result.summary)
    assert_not Product.exists?(slug: "linen-shirt")
    assert_not Category.exists?(name: "Shirts")
    assert_not ActivityEvent.exists?(action: "products.imported")
  end

  test "one bad row means nothing is imported, and every error names its spreadsheet row" do
    file = csv_file([
      new_product_row,
      new_product_row("Handle" => "wool-scarf", "Title" => "Wool Scarf", "Variant SKU" => "SCARF", "Variant price" => "abc"),
      new_product_row("Handle" => "silk-tie", "Title" => "Silk Tie", "Variant SKU" => "TIE", "Variant stock" => "-2", "Status" => "live", "GST rate (%)" => "7"),
      new_product_row("Handle" => "Bad Handle!", "Variant SKU" => "X1"),
      new_product_row("Handle" => "cap", "Title" => "", "Variant SKU" => "LIN-S"),
      new_product_row("Handle" => "mug", "Title" => "Mug", "Variant SKU" => "TEE-M"),
    ])

    result = importer(file).import!

    assert_not result.ok?
    assert_equal [
      [3, "Variant price \"abc\" isn't a price. Write it like 1299 or 1299.50."],
      [4, "Status \"live\" isn't one of active, inactive, archived, draft."],
      [4, "Variant stock \"-2\" must be a whole number, 0 or more."],
      [5, "Handle \"bad handle!\" can only have lowercase letters, numbers and single hyphens, like linen-shirt."],
      [6, "Title is empty."],
      [6, "SKU \"LIN-S\" is already on row 2."],
      [7, "SKU \"TEE-M\" is already used by another product."],
    ], messages(result)
    assert_not Product.exists?(slug: "linen-shirt")
    assert_not Category.exists?(name: "Shirts")
  end

  test "the model's own rules are reported on the product's row" do
    result = importer(csv_file([new_product_row("GST rate (%)" => "7", "HSN code" => "12")])).preview

    assert_equal [2, 2], result.errors.map(&:row)
    assert_match(/Gst rate must be an official GST rate/, result.errors.map(&:message).join)
    assert_match(/Hsn code must be 4 to 8 digits/, result.errors.map(&:message).join)
  end

  test "MRP: exported and imported back, set, cleared by a blank cell, kept when the column is left out" do
    variant = @tee.variants.first
    variant.update!(mrp: BigDecimal("39.99"))
    rows = CSV.parse(ProductCsv::Exporter.new(@store).to_csv.delete_prefix(ProductCsv::BOM), headers: true)
    assert_equal "39.99", rows.find { |row| row["Variant SKU"] == variant.sku }["Variant MRP"]

    with_mrp = ->(value) { csv_file([{ "Handle" => "classic-tee", "Variant SKU" => variant.sku, "Variant MRP" => value }], headers: ["Handle", "Variant SKU", "Variant MRP"]) }

    assert importer(with_mrp.call("₹1,000")).import!.ok?
    assert_equal BigDecimal("1000"), variant.reload.mrp

    assert importer(csv_file([{ "Handle" => "classic-tee", "Variant SKU" => variant.sku, "Variant stock" => "3" }],
                             headers: ["Handle", "Variant SKU", "Variant stock"])).import!.ok?
    assert_equal BigDecimal("1000"), variant.reload.mrp, "a file without the column leaves it"

    assert importer(with_mrp.call("")).import!.ok?
    assert_nil variant.reload.mrp
  end

  test "specifications: exported one per line, and the imported list replaces the product's" do
    @tee.product_attributes.create!(key: "Material", value: "Cotton")
    @tee.product_attributes.create!(key: "Fit", value: "Regular")
    rows = CSV.parse(ProductCsv::Exporter.new(@store).to_csv.delete_prefix(ProductCsv::BOM), headers: true)
    assert_equal "Material: Cotton\nFit: Regular", rows.find { |row| row["Handle"] == "classic-tee" }["Specifications"]

    sku = @tee.variants.first.sku
    with_specs = ->(value) { csv_file([{ "Handle" => "classic-tee", "Variant SKU" => sku, "Specifications" => value }], headers: ["Handle", "Variant SKU", "Specifications"]) }
    material_id = @tee.product_attributes.find_by(key: "Material").id

    result = importer(with_specs.call("material: Organic cotton\nNeck: Round\n")).import!
    assert result.ok?, messages(result).inspect
    assert_equal 1, result.summary[:products_updated]
    assert_equal([["material", "Organic cotton"], %w[Neck Round]], @tee.reload.product_attributes.map { |a| [a.key, a.value] })
    assert_equal material_id, @tee.product_attributes.first.id, "a name already there keeps its row"

    assert importer(csv_file([{ "Handle" => "classic-tee", "Variant SKU" => sku, "Variant stock" => "4" }], headers: ["Handle", "Variant SKU", "Variant stock"])).import!.ok?
    assert_equal 2, @tee.reload.product_attributes.size, "a file without the column leaves them"

    assert importer(with_specs.call("")).import!.ok?
    assert_empty @tee.reload.product_attributes
  end

  test "specifications: a line without a name and value, or a repeated name, is an error on its row" do
    sku = @tee.variants.first.sku
    file = ->(value) { csv_file([{ "Handle" => "classic-tee", "Variant SKU" => sku, "Specifications" => value }], headers: ["Handle", "Variant SKU", "Specifications"]) }

    assert_equal [[2, "Specification \"Cotton\" should be a name and a value, like Warranty: 1 year."]], messages(importer(file.call("Cotton")).import!)
    assert_equal [[2, "Specification Material is listed more than once."]], messages(importer(file.call("Material: Cotton\nMATERIAL: Linen")).import!)
    assert_empty @tee.reload.product_attributes
  end

  test "MRP: a bad value, or a price above the MRP, is an error on its row" do
    sku = @tee.variants.first.sku
    file = csv_file([{ "Handle" => "classic-tee", "Variant SKU" => sku, "Variant MRP" => "abc" }], headers: ["Handle", "Variant SKU", "Variant MRP"])
    assert_equal [[2, "Variant MRP \"abc\" isn't a price. Write it like 1499 or 1499.50, or leave it empty."]], messages(importer(file).preview)

    file = csv_file([{ "Handle" => "classic-tee", "Variant SKU" => sku, "Variant price" => "50", "Variant MRP" => "40" }],
                    headers: ["Handle", "Variant SKU", "Variant price", "Variant MRP"])
    result = importer(file).preview
    assert_equal [2], result.errors.map(&:row)
    assert_match(/price can't be more than the MRP/, result.errors.first.message)
  end

  test "a blank price or stock on a known variant is an error, not a zero" do
    file = -> { csv_file([{ "Handle" => "classic-tee", "Variant SKU" => "TEE-M", "Variant price" => "", "Variant stock" => " " }],
                         headers: ["Handle", "Variant SKU", "Variant price", "Variant stock"]) }

    assert_equal [[2, "Variant price is empty."], [2, "Variant stock is empty."]], messages(importer(file.call, update_stock: true).preview)
    assert_equal [[2, "Variant price is empty."]], messages(importer(file.call).preview), "the stock column isn't read for saved variants"
  end

  test "re-importing an export leaves units sold since the export sold, unless the admin asks to update stock" do
    csv = ProductCsv::Exporter.new(@store).to_csv
    variant = product_variants(:tshirt_medium)
    variant.update_columns(stock: variant.stock - 3) # sold after the export

    result = importer(upload(csv)).import!

    assert result.ok?, messages(result).inspect
    assert_equal 47, variant.reload.stock
    assert_equal 1, result.summary[:stock_ignored], "the preview can say how many stock figures in the file were not used"

    importer(upload(csv), update_stock: true).import!
    assert_equal 50, variant.reload.stock
  end

  test "a category path with an empty level is an error that shows how to write one" do
    file = csv_file([{ "Handle" => "classic-tee", "Category" => "Kitchen > > Knives", "Variant SKU" => @tee.variants.first.sku }],
                    headers: ["Handle", "Category", "Variant SKU"])

    assert_equal [[2, "Category \"Kitchen > > Knives\" has an empty level. Write it like Kitchen > Knives."]], messages(importer(file).import!)
  end

  test "a new product needs a title, a category, a price and stock" do
    file = csv_file([{ "Handle" => "bare", "Variant SKU" => "BARE-1" }], headers: ["Handle", "Variant SKU"])

    assert_equal [
      [2, "Title is needed for a new product."],
      [2, "Category is needed for a new product."],
      [2, "Variant price is needed for a new variant."],
      [2, "Variant stock is needed for a new variant."],
    ], messages(importer(file).preview)
  end

  test "headers are matched ignoring case and spaces, and Excel's byte-order mark is skipped" do
    text = "#{ProductCsv::BOM} handle ,VARIANT SKU,variant price\nclassic-tee,TEE-M,40\n"

    assert importer(upload(text)).import!.ok?
    assert_equal BigDecimal("40"), product_variants(:tshirt_medium).reload.price
  end

  test "a title line above the column names (Apple Numbers adds the table's name) is skipped" do
    with_error = "products-2026-12-03\r\nHandle,Variant SKU,Variant price\r\nclassic-tee,TEE-M,40\r\n,TEE-L,40\r\n"
    assert_equal [[4, "Handle is empty. Every row needs the product's handle."]], messages(importer(upload(with_error)).preview),
                 "rows keep their spreadsheet numbers"

    assert importer(upload("products-2026-12-03\r\nHandle,Variant SKU,Variant price\r\nclassic-tee,TEE-M,40\r\n")).import!.ok?
    assert_equal BigDecimal("40"), product_variants(:tshirt_medium).reload.price
  end

  test "files that can't be read are rejected before anything runs" do
    assert_equal [[nil, "The file has no Handle or Variant SKU column. Start from an exported file to get the right columns."]],
                 messages(importer(upload("Name,Price\nShirt,10\n")).preview)
    assert_equal [[nil, "The file isn't UTF-8 text. In your spreadsheet, save it as \"CSV UTF-8\"."]],
                 messages(importer(upload("Handle,Variant SKU\ncaf\xE9,X\n".b)).preview)
    assert_equal [[nil, "The file has no products."]], messages(importer(upload("Handle,Variant SKU\n")).preview)
    assert_match(/couldn't be read as CSV/, messages(importer(upload("Handle,Variant SKU\n\"open,X\n")).preview).first.last)
  end

  test "files over the row limit are rejected" do
    limit = ProductCsv::Importer::MAX_ROWS
    rows = Array.new(limit + 1) { |i| { "Handle" => "p#{i}", "Variant SKU" => "S#{i}" } }

    assert_equal [[nil, "The file has #{limit + 1} rows; the limit is #{limit}. Split it into smaller files."]],
                 messages(importer(csv_file(rows, headers: ["Handle", "Variant SKU"])).preview)
  end

  test "a line shorter than the header leaves the missing columns as they are" do
    @tee.update!(description: "Soft cotton", hsn_code: "6109")

    result = importer(upload("Handle,Variant SKU,Description,HSN code\nclassic-tee,TEE-M\n")).import!

    assert result.ok?, messages(result).inspect
    assert_equal ["Soft cotton", "6109"], [@tee.reload.description, @tee.hsn_code]
  end

  test "a draft product with no variants is exported and imports back unchanged" do
    draft = Product.create!(organization: @store, category: @tee.category, name: "Still being written", status: "draft")

    csv = ProductCsv::Exporter.new(@store).to_csv
    assert_includes csv, draft.slug

    result = importer(upload(csv)).preview
    assert result.ok?, messages(result).inspect
  end

  test "a cell starting with a line break is escaped like any other formula" do
    assert_equal "'\n=1+1", ProductCsv.escape_formula("\n=1+1")
  end

  test "a formula behind leading spaces is escaped, and comes back as it was" do
    assert_equal "' =1+1", ProductCsv.escape_formula(" =1+1")
    assert_equal " =1+1", ProductCsv.unescape_formula("' =1+1")
    assert_equal "  plain", ProductCsv.escape_formula("  plain")
    assert_equal "' plain", ProductCsv.unescape_formula("' plain")
  end
end
