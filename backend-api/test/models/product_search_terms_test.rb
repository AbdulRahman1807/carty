# frozen_string_literal: true

require "test_helper"

# The shopping assistant's keyword index follows the catalogue on its own, with no code changes
# for new products or categories, and whether or not the assistant is enabled.
class ProductSearchTermsTest < ActiveSupport::TestCase
  setup do
    @org = Organization.create!(name: "Index Store", slug: "index-#{SecureRandom.hex(4)}")
    @parent = Category.create!(name: "Footwear", org_id: @org.id)
    @category = Category.create!(name: "Sneakers", org_id: @org.id, parent: @parent)
    @product = Product.create!(organization: @org, category: @category, name: "Everyday Low-Tops", status: "active",
                               variants_attributes: [{ name: "Standard", sku: "IDX-#{SecureRandom.hex(4)}", price: 1999, stock: 3, is_active: true },
                                                     { name: "Off White", sku: "IDX-#{SecureRandom.hex(4)}", price: 1999, stock: 3, is_active: true },])
  end

  test "a new product's category, parent category and variant names are indexed straight away" do
    assert_equal "Sneakers Footwear Off White", @product.reload.search_terms
  end

  test "attributes are indexed as they are added, changed and removed" do
    attribute = @product.product_attributes.create!(key: "material", value: "canvas")
    assert_includes @product.reload.search_terms, "material canvas"

    attribute.update!(value: "leather")
    assert_includes @product.reload.search_terms, "material leather"

    attribute.destroy!
    assert_not_includes @product.reload.search_terms, "material"
  end

  test "variants are indexed by name while active" do
    variant = @product.variants.create!(name: "Navy", sku: "IDX-#{SecureRandom.hex(4)}", price: 1999, stock: 1, is_active: true)
    assert_includes @product.reload.search_terms, "Navy"

    variant.update!(is_active: false)
    assert_not_includes @product.reload.search_terms, "Navy"
  end

  test "renaming a category re-indexes its products and its subcategories' products" do
    @parent.update!(name: "Shoes")

    assert_equal "Sneakers Shoes Off White", @product.reload.search_terms
  end

  test "moving a product to another category re-indexes it" do
    @product.update!(category: Category.create!(name: "Sandals", org_id: @org.id))

    assert_equal "Sandals Off White", @product.reload.search_terms
  end

  test "the keyword index is kept with the assistant switched off" do
    Ai.with_enabled(false) do
      @category.update!(name: "Trainers")
    end

    assert_includes @product.reload.search_terms, "Trainers"
    assert_equal 1, Product.where(id: @product.id).where("search_vector @@ plainto_tsquery('english', 'trainers')").count
  end
end
