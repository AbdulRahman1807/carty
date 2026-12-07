# frozen_string_literal: true

require "test_helper"

class ProductOptionNamesTest < ActiveSupport::TestCase
  setup do
    @product = products(:tshirt)
  end

  def variant(name, sku)
    { name: name, sku: sku, price: 100, stock: 5, is_active: true }
  end

  test "a variant's choices are read from its name" do
    assert_equal ["Black", "M"], ProductVariant.new(name: "Black / M").option_values
    assert_equal ["3/4 sleeve", "M"], ProductVariant.new(name: "3/4 sleeve / M").option_values
    assert_equal ["Medium"], ProductVariant.new(name: "Medium").option_values
  end

  test "a product with no option names accepts any variant names" do
    assert @product.update(variants_attributes: [variant("Whatever name", "FREE-1")])
  end

  test "option names are tidied: trimmed, blanks dropped" do
    @product.variants.each(&:destroy)
    @product.reload.update!(option_names: ["  Colour ", "", "Size"],
                            variants_attributes: [variant("Black / M", "OPT-1")])

    assert_equal ["Colour", "Size"], @product.reload.option_names
  end

  test "at most two options, each short, none repeated" do
    @product.option_names = ["Colour", "Size", "Fit"]
    assert_not @product.valid?
    assert_includes @product.errors[:option_names], "can list at most 2 options"

    @product.option_names = ["x" * 31]
    assert_not @product.valid?
    assert_includes @product.errors[:option_names], "must be 30 characters or fewer each"

    @product.option_names = ["Size", "size"]
    assert_not @product.valid?
    assert_includes @product.errors[:option_names], "can't repeat a name"
  end

  test "every variant must be named by one choice per option, in order" do
    @product.variants.each(&:destroy)
    @product.reload
    @product.option_names = ["Colour", "Size"]
    @product.variants.build(variant("Black / M", "OPT-A"))
    @product.variants.build(variant("Navy", "OPT-B"))
    @product.variants.build(variant("Red / ", "OPT-C"))

    assert_not @product.valid?
    messages = @product.errors[:base]
    assert_includes messages, 'Variant "Navy" should be named like <Colour> / <Size>.'
    assert_includes messages, 'Variant "Red / " should be named like <Colour> / <Size>.'
    assert(messages.none? { |message| message.include?("Black / M") })
  end

  test "no two variants make the same choice, whatever the capitals" do
    @product.variants.each(&:destroy)
    @product.reload
    @product.option_names = ["Colour", "Size"]
    @product.variants.build(variant("Black / M", "DUP-A"))
    @product.variants.build(variant("black / m", "DUP-B"))

    assert_not @product.valid?
    assert_includes @product.errors[:base], "More than one variant is black / m."
  end

  test "a variant being removed is not checked" do
    @product.variants.each(&:destroy)
    @product.reload
    @product.option_names = ["Colour", "Size"]
    @product.variants.build(variant("Black / M", "RM-A"))
    stale = @product.variants.build(variant("Odd name", "RM-B"))
    stale.mark_for_destruction

    assert @product.valid?
  end
end
