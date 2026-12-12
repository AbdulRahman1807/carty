# frozen_string_literal: true

require "test_helper"

# The values products hold for the store's fields, and changing a field that has them.
class ProductFieldValuesTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @product = products(:tshirt)
    @other_product = Product.create!(org_id: @org.id, name: "Chef Knife", category: categories(:clothing), status: "draft")
  end

  def field(label, kind: "text", **attributes)
    ProductField.create!(organization: @org, label: label, kind: kind, **attributes)
  end

  def spec(key, value, product: @product, field: nil)
    ProductAttribute.create!(product: product, key: key, value: value, product_field: field)
  end

  # --- Values by kind ----------------------------------------------------------------------------

  test "a pick list value must be a choice, and is saved in the choice's spelling" do
    material = field("Material", kind: "pick_list", choices: %w[Cotton Linen])

    assert_equal "Linen", spec("", " linen ", field: material).value

    wrong = ProductAttribute.new(product: @other_product, value: "Silk", product_field: material)
    assert_not wrong.valid?
    assert_equal ["Value for Material must be one of: Cotton, Linen"], wrong.errors.full_messages
  end

  test "a number value is digits, with the unit left to the field" do
    height = field("Heel height", kind: "number", unit: "cm")

    %w[7 7.5 -2].each { |value| assert ProductAttribute.new(product: @product, value: value, product_field: height).valid?, value }

    ["7 cm", "seven", ".5", "7,5"].each do |value|
      row = ProductAttribute.new(product: @product, value: value, product_field: height)
      assert_not row.valid?, value
      assert_equal ["Value for Heel height must be a number, without the unit"], row.errors.full_messages
    end
  end

  test "a value for a field the product's category doesn't offer is kept" do
    steel = field("Blade steel")

    assert spec("", "VG-10", field: steel).persisted?
    assert_not_includes @product.applicable_fields, steel
    @product.reload.name = "Renamed"
    assert @product.save, @product.errors.full_messages.to_sentence
  end

  test "a product can't hold two values for one field" do
    material = field("Material")
    @product.product_attributes.build(product_field: material, value: "Cotton")
    @product.product_attributes.build(product_field: material, value: "Linen")

    assert_not @product.valid?
    assert_includes @product.errors.full_messages.to_sentence, "Material"
    assert_includes @product.errors.full_messages.to_sentence, "more than once"
  end

  test "a field that no longer exists is refused rather than failing in the database" do
    row = ProductAttribute.new(product: @product, key: "Gone", value: "x", product_field_id: 0)

    assert_not row.valid?
    assert_includes row.errors.full_messages, "That product field no longer exists"
  end

  # --- Changing a field's kind or choices ----------------------------------------------------------

  test "a kind changes when every value fits the new one" do
    length = field("Length")
    spec("", "12.5", field: length)

    assert length.update(kind: "number", unit: "mm"), length.errors.full_messages.to_sentence
  end

  test "a kind doesn't change while a value wouldn't fit, and the products holding it are named" do
    length = field("Length")
    spec("", "12", field: length)
    spec("", "about a foot", product: @other_product, field: length)

    assert_not length.update(kind: "number")
    message = length.errors.full_messages.to_sentence
    assert_includes message, "about a foot"
    assert_includes message, "Chef Knife"
    assert_not_includes message, @product.name
    assert_equal "text", length.reload.kind
  end

  test "text becomes a pick list once the values are choices, in one spelling each" do
    material = field("Material")
    first = spec("", "cotton", field: material)
    second = spec("", "Silk", product: @other_product, field: material)

    assert_not material.update(kind: "pick_list", choices: %w[Cotton])
    assert_equal ["Silk"], material.values_missing_from_choices
    assert_equal "text", material.reload.kind

    material.assign_attributes(kind: "pick_list", choices: %w[Cotton], add_values_as_choices: true)
    assert material.save, material.errors.full_messages.to_sentence
    assert_equal %w[Cotton Silk], material.reload.choices
    assert_equal %w[Cotton Silk], ([first, second].map { |row| row.reload.value })
  end

  test "a list made only from the values takes each one's commonest spelling" do
    colour = field("Colour family")
    spec("", "blue", field: colour)
    spec("", "Blue", product: @other_product, field: colour)
    third = Product.create!(org_id: @org.id, name: "Third", status: "draft")
    spec("", "Blue", product: third, field: colour)

    colour.assign_attributes(kind: "pick_list", choices: [], add_values_as_choices: true)

    assert colour.save, colour.errors.full_messages.to_sentence
    assert_equal ["Blue"], colour.choices
  end

  test "a choice in use can't be dropped, even while the kind stays" do
    material = field("Material", kind: "pick_list", choices: %w[Cotton Linen])
    spec("", "Linen", field: material)

    assert_not material.update(choices: %w[Cotton])
    assert_includes material.errors.full_messages.to_sentence, "Linen"
    assert_includes material.errors.full_messages.to_sentence, @product.name
  end

  test "a pick list and a number change into each other only if the values allow" do
    size = field("Size", kind: "pick_list", choices: %w[38 40])
    spec("", "38", field: size)

    assert size.update(kind: "number"), size.errors.full_messages.to_sentence
    assert size.update(kind: "text")
  end
end
