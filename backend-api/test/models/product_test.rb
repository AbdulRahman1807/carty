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
end
