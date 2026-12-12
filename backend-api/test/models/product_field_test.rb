# frozen_string_literal: true

require "test_helper"

# The store's own product fields ("Blade steel", "Size"), the categories that offer them and the
# specifications that hold their values.
class ProductFieldTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @clothing = categories(:clothing)
    @shirts = Category.create!(org_id: @org.id, name: "Shirts", parent: @clothing)
    @product = products(:tshirt)
  end

  def field(label, kind: "text", **attributes)
    ProductField.create!(organization: @org, label: label, kind: kind, **attributes)
  end

  def spec(key, value, product: @product, field: nil)
    ProductAttribute.create!(product: product, key: key, value: value, product_field: field)
  end

  def other_store
    @other_store ||= Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
  end

  # --- Definitions -----------------------------------------------------------------------------

  test "the key is made from the label once, and stays when the label changes" do
    steel = field("  Blade   Steel ")

    assert_equal ["Blade Steel", "blade-steel"], [steel.label, steel.key]
    steel.update!(label: "Steel")
    assert_equal "blade-steel", steel.reload.key
  end

  test "a label with no latin letters still gets a key, and keys don't repeat" do
    first = field("धातु")
    second = field("+++")

    assert_equal ["field", "field-2"], [first.key, second.key]
    assert_equal "field-3", field("***").key
  end

  test "labels are unique in a store, ignoring case, and two stores can share one" do
    field("Material")
    repeat = ProductField.new(organization: @org, label: "material", kind: "text")

    assert_not repeat.valid?
    assert_includes repeat.errors[:label].to_sentence, "taken"
    assert ProductField.create!(organization: other_store, label: "Material", kind: "text")
  end

  test "a new field goes last" do
    assert_equal [0, 1], [field("A"), field("B")].map(&:position)
  end

  test "a pick list needs choices, each once" do
    assert_not ProductField.new(organization: @org, label: "Size", kind: "pick_list", choices: ["", "  "]).valid?
    assert_not ProductField.new(organization: @org, label: "Size", kind: "pick_list", choices: %w[M m]).valid?
    assert_not ProductField.new(organization: @org, label: "Size", kind: "pick_list", choices: ["x" * 251]).valid?

    assert_equal ["S", "Extra large"], field("Size", kind: "pick_list", choices: [" S ", "", "Extra   large"]).choices
  end

  test "each kind keeps only its own settings" do
    text = field("Note", choices: %w[a], unit: "mm", filterable: true)
    number = field("Length", kind: "number", unit: " mm ", choices: %w[a], filterable: true)
    list = field("Size", kind: "pick_list", choices: %w[S], unit: "mm", filterable: true)

    assert_equal [[], nil, false], [text.choices, text.unit, text.filterable]
    assert_equal [[], "mm", false], [number.choices, number.unit, number.filterable]
    assert_equal [%w[S], nil, true], [list.choices, list.unit, list.filterable]
    assert_not ProductField.new(organization: @org, label: "Odd", kind: "colour").valid?
  end

  # --- Values ----------------------------------------------------------------------------------

  test "a specification linked to a field takes the field's label as its name" do
    material = field("Material")

    assert_equal "Material", spec("material", "Linen", field: material).key
  end

  test "renaming a linked specification itself makes it an ordinary one again" do
    row = spec("Material", "Linen", field: field("Material"))

    row.update!(key: "Fabric")

    assert_nil row.reload.product_field_id
    assert_equal "Fabric", row.key
  end

  test "another store's field can't be used" do
    theirs = ProductField.create!(organization: other_store, label: "Material", kind: "text")
    row = ProductAttribute.new(product: @product, key: "Material", value: "Linen", product_field: theirs)

    assert_not row.valid?
  end

  # --- Renaming --------------------------------------------------------------------------------

  def collection(name, key, org: @org)
    Collection.create!(name: name, organization: org, kind: "automatic", sort_order: "newest",
                       rules: { "attribute_key" => key, "attribute_value" => "Linen" })
  end

  test "renaming a field renames its values, the collection rules naming it and the search terms" do
    material = field("Material")
    linked = spec("Material", "Linen", field: material)
    ours = collection("Linen things", "MATERIAL")
    theirs = collection("Their linen", "Material", org: other_store)
    loose = Product.create!(name: "Bag", organization: @org, status: "draft")
    unlinked = spec("Material", "Jute", product: loose)

    material.update!(label: "Fabric")

    assert_equal "Fabric", linked.reload.key
    assert_equal "Material", unlinked.reload.key
    assert_equal "Fabric", ours.reload.rules["attribute_key"]
    assert_equal "Material", theirs.reload.rules["attribute_key"]
    assert_includes @product.reload.search_terms, "Fabric Linen"
  end

  test "a rename is refused while a product has another specification with the new name" do
    material = field("Material")
    linked = spec("Material", "Linen", field: material)
    spec("fabric", "Cotton")

    assert_not material.update(label: "Fabric")

    assert_includes material.errors.full_messages.to_sentence, "Classic Tee"
    assert_equal "Material", linked.reload.key
    assert_equal "Material", material.reload.label
  end

  test "a rename is refused while a collection would lose products that name the field as an ordinary specification" do
    material = field("Material")
    spec("Material", "Linen")
    linen = collection("Linen things", "material")

    assert_not material.update(label: "Fabric")

    assert_includes material.errors.full_messages.to_sentence, "Linen things"
    assert_equal "material", linen.reload.rules["attribute_key"]
    assert_includes linen.products_scope, @product
  end

  test "a rename is refused while a collection would gain products that have the new name" do
    material = field("Material")
    spec("Fabric", "linen")
    collection("Linen things", "Material")

    assert_not material.update(label: "Fabric")
    assert_includes material.errors.full_messages.to_sentence, "Linen things"
  end

  test "a change of capitals changes no collection's products, so it isn't refused" do
    material = field("material")
    spec("Material", "Linen")
    collection("Linen things", "material")

    assert material.update(label: "Material")
  end

  test "a field with more choices than a person would type can still be changed" do
    brands = field("Brand", kind: "pick_list", choices: Array.new(201) { |n| "Brand #{n}" })

    assert brands.update(label: "Maker")
  end

  test "changing only the capitals of a label renames its values too" do
    material = field("material")
    linked = spec("material", "Linen", field: material)

    material.update!(label: "Material")

    assert_equal "Material", linked.reload.key
  end

  test "a rename that fails part way changes nothing" do
    material = field("Material")
    linked = spec("Material", "Linen", field: material)
    rule = collection("Linen things", "Material")
    ActiveRecord::Base.connection.execute(<<~SQL.squish)
      ALTER TABLE collections ADD CONSTRAINT no_fabric CHECK (rules->>'attribute_key' IS DISTINCT FROM 'Fabric')
    SQL

    assert_raises(ActiveRecord::StatementInvalid) { material.update!(label: "Fabric") }

    assert_equal ["Material", "Material", "Material"],
                 [material.reload.label, linked.reload.key, rule.reload.rules["attribute_key"]]
  end

  # --- Changes that would leave values behind --------------------------------------------------

  test "the kind can't change while a value wouldn't fit the new one" do
    material = field("Material")
    spec("Material", "Linen", field: material)

    assert_not material.update(kind: "number")
    assert_includes material.errors[:kind].to_sentence, "Linen wouldn't fit, on Classic Tee"
    assert_equal "text", material.reload.kind

    assert field("Note").update(kind: "number")
  end

  test "a choice in use can't be removed, and a new spelling of one is carried to its values" do
    size = field("Size", kind: "pick_list", choices: ["medium", "Large"])
    row = spec("Size", "medium", field: size)

    assert_not size.update(choices: ["Large"])
    assert_includes size.errors[:choices].to_sentence, "medium"

    assert size.update(choices: ["Medium"])
    assert_equal "Medium", row.reload.value
    assert_includes @product.reload.search_terms, "Size Medium"
  end

  # --- Deleting --------------------------------------------------------------------------------

  test "deleting a field keeps its values as ordinary specifications" do
    material = field("Material")
    row = spec("Material", "Linen", field: material)
    @shirts.category_product_fields.create!(product_field: material)

    material.destroy!

    assert_equal [nil, "Material", "Linen"], row.reload.values_at(:product_field_id, :key, :value)
    assert_empty CategoryProductField.where(product_field_id: material.id)
  end

  test "deleting a category takes only its field assignments" do
    material = field("Material")
    @shirts.category_product_fields.create!(product_field: material)

    assert @shirts.destroy

    assert ProductField.exists?(material.id)
    assert_empty CategoryProductField.where(product_field_id: material.id)
  end

  # --- Which fields a product has --------------------------------------------------------------

  test "all-product fields first in the store's order, then each category's from the top down" do
    brand = field("Brand", all_products: true)
    care = field("Care")
    fit = field("Fit")
    collar = field("Collar")
    field("Blade")
    warranty = field("Warranty", all_products: true)
    @clothing.category_product_fields.create!(product_field: care, position: 0)
    @shirts.category_product_fields.create!(product_field: collar, position: 1)
    @shirts.category_product_fields.create!(product_field: fit, position: 0)
    @shirts.category_product_fields.create!(product_field: care, position: 2)
    @product.update!(category: @shirts)

    assert_equal [brand, warranty, care, fit, collar], @product.applicable_fields
    @product.category = nil
    assert_equal [brand, warranty], @product.applicable_fields
  end
end
