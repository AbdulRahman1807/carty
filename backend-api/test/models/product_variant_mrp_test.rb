# frozen_string_literal: true

require "test_helper"

class ProductVariantMrpTest < ActiveSupport::TestCase
  setup do
    @variant = products(:tshirt).variants.first
    @variant.update!(price: BigDecimal("499"), mrp: nil)
  end

  test "MRP is optional, and may equal or exceed the price" do
    assert @variant.valid?
    @variant.mrp = BigDecimal("499")
    assert @variant.valid?
    @variant.mrp = BigDecimal("799")
    assert @variant.valid?
  end

  test "the price can't be above the MRP, whichever of the two changes" do
    @variant.mrp = BigDecimal("399")
    assert_not @variant.valid?
    assert_includes @variant.errors[:price], "can't be more than the MRP (₹399.00)"

    @variant.update!(mrp: BigDecimal("599"))
    @variant.price = BigDecimal("600")
    assert_not @variant.valid?
  end

  test "an MRP must be more than zero, and an empty one is none" do
    @variant.mrp = 0
    assert_not @variant.valid?
    @variant.mrp = ""
    assert_nil @variant.mrp
    assert @variant.valid?
  end

  test "the database refuses a price above the MRP too" do
    assert_raises(ActiveRecord::StatementInvalid) do
      @variant.update_columns(mrp: BigDecimal("100"))
    end
  end

  test "the API sends the MRP as a decimal string, or null" do
    assert_nil ProductVariantBlueprint.render_as_json(@variant)["mrp"]
    @variant.update!(mrp: BigDecimal("799.50"))
    json = ProductVariantBlueprint.render_as_json(@variant)
    assert_equal "799.5", json["mrp"]
    assert_kind_of String, json["price"]
  end
end
