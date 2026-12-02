require "test_helper"

class ProductTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @category = categories(:clothing)
  end

  test "valid product with variant can be created" do
    product = Product.new(
      name: "Oxford Cotton Shirt",
      description: "Crisp white button-down shirt",
      status: "active",
      organization: @org,
      category: @category
    )
    product.variants.build(
      name: "Large",
      price: 49.99,
      stock: 20,
      sku: "OXF-L",
      is_active: true
    )
    assert product.valid?
  end

  test "requires product name" do
    product = Product.new(
      name: "",
      status: "active",
      organization: @org,
      category: @category
    )
    product.variants.build(name: "Standard", price: 10, stock: 5)
    assert_not product.valid?
    assert_includes product.errors[:name], "can't be blank"
  end

  test "requires at least one variant" do
    product = Product.new(
      name: "Variantless Product",
      status: "active",
      organization: @org,
      category: @category
    )
    assert_not product.valid?
    assert_includes product.errors[:base], "Product must have at least one variant"
  end

  test "validates status inclusion" do
    product = Product.new(
      name: "Bad Status Item",
      status: "discarded",
      organization: @org,
      category: @category
    )
    product.variants.build(name: "Standard", price: 10, stock: 5)
    assert_not product.valid?
    assert_includes product.errors[:status], "discarded is not a valid status"
  end

  test "two variants of one product can't share a SKU, so the save fails cleanly instead of at the database" do
    product = Product.new(name: "Twin SKU Tee", status: "active", organization: @org, category: @category)
    product.variants.build(name: "S", sku: "TWIN-1", price: 10, stock: 1)
    product.variants.build(name: "M", sku: "TWIN-1", price: 10, stock: 1)

    assert_not product.save
    assert_includes product.errors.full_messages, "SKU TWIN-1 is used by more than one variant."
  end

  test "a variant being removed doesn't count towards duplicate SKUs" do
    product = Product.create!(name: "Swap SKU Tee", status: "active", organization: @org, category: @category,
                              variants_attributes: [{ name: "S", sku: "SWAP-1", price: 10, stock: 1 }])
    old = product.variants.first

    product.update!(variants_attributes: [{ id: old.id, _destroy: "1" }, { name: "S2", sku: "SWAP-2", price: 10, stock: 1 }])
    assert_equal ["SWAP-2"], product.reload.variants.map(&:sku)
  end
end
