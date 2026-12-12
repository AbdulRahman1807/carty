# frozen_string_literal: true

require "test_helper"

# "Make this a field": turning specifications of one name into a field's values.
class ProductFieldLinkingTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    ProductAttribute.delete_all
    @shirt = products(:tshirt)
    @knife = Product.create!(org_id: @org.id, name: "Chef Knife", status: "draft")
    @pan = Product.create!(org_id: @org.id, name: "Pan", status: "draft")
  end

  def spec(key, value, product: @shirt)
    ProductAttribute.create!(product: product, key: key, value: value)
  end

  def linking(name, **attributes)
    field = ProductField.new(organization: @org, label: name, **attributes)
    ProductFieldLinking.new(field, name)
  end

  test "names in use are listed once however they were typed, with how many products use them" do
    spec("material", "Cotton")
    spec("Material", "Silk", product: @knife)
    spec("Material", "Steel", product: @pan)
    spec("Made in", "Sheffield", product: @knife)
    other = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
    theirs = Product.create!(org_id: other.id, name: "Theirs", status: "draft")
    spec("Secret", "x", product: theirs)

    assert_equal [{ name: "Made in", products_count: 1, field_id: nil }, { name: "Material", products_count: 3, field_id: nil }],
                 ProductFieldLinking.other_names(@org.id)
  end

  test "a preview says what would link and changes nothing" do
    row = spec("Weight", "200")
    spec("weight", "about 1 kg", product: @knife)

    result = linking("Weight", kind: "number", unit: "g").preview

    assert_equal 1, result[:linked_count]
    assert_equal [{ product_id: @knife.id, product_name: "Chef Knife", value: "about 1 kg", reason: "must be a number, without the unit" }],
                 result[:unlinked]
    assert_nil row.reload.product_field_id
    assert_equal 0, ProductField.where(org_id: @org.id).count
  end

  test "a new pick list takes its choices from the values, and links every row" do
    first = spec("material", "cotton")
    second = spec("Material", "Cotton", product: @knife)
    third = spec("Material", "Cotton", product: @pan)

    change = linking("Material", kind: "pick_list")
    assert change.apply!, change.field.errors.full_messages.to_sentence

    assert_equal ["Cotton"], change.field.choices
    assert_equal [["Material", "Cotton", change.field.id]] * 3, ([first, second, third].map { |row| row.reload.values_at(:key, :value, :product_field_id) })
    assert_includes @shirt.reload.search_terms, "Material Cotton"
  end

  test "a second value on one product stays an ordinary specification" do
    spec("Colour", "Red")
    second = spec("colour", "Blue")

    change = linking("Colour", kind: "text")
    assert change.apply!

    assert_equal "already has a value for this field", change.result[:unlinked].sole[:reason]
    assert_nil second.reload.product_field_id
  end

  test "rows join a field that already has the name, adding choices only when asked" do
    material = ProductField.create!(organization: @org, label: "Material", kind: "pick_list", choices: %w[Cotton])
    fits = spec("material", "COTTON")
    silk = spec("Material", "Silk", product: @knife)

    change = ProductFieldLinking.new(material, "Material")
    assert change.apply!
    assert_equal ["Cotton", material.id], fits.reload.values_at(:value, :product_field_id)
    assert_nil silk.reload.product_field_id

    assert ProductFieldLinking.new(material, "Material", add_values_as_choices: true).apply!
    assert_equal %w[Cotton Silk], material.reload.choices
    assert_equal material.id, silk.reload.product_field_id
  end

  test "a field that can't be saved links nothing" do
    row = spec("Material", "x" * 3)
    ProductField.create!(organization: @org, label: "material", kind: "text")

    change = linking("Material", kind: "text")

    assert_not change.apply!
    assert_nil row.reload.product_field_id
  end
end
