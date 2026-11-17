require "test_helper"

# Product and category URL slugs (friendly_id): readable, unique within a store, and stable.
class SlugTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @other_store = Organization.create!(name: "Other", slug: "other-store", is_active: true)
  end

  def product(name, store: @store, category: categories(:clothing))
    item = Product.new(name: name, organization: store, status: "active", category: category)
    item.variants.build(name: "Standard", sku: "SKU-#{SecureRandom.hex(4)}", price: 10, stock: 5)
    item.tap(&:save!)
  end

  test "a product's slug comes from its name" do
    assert_equal "linen-shirt", product("Linen Shirt").slug
    assert_equal "kurta-cotton-blend", product("Kurta (Cotton / Blend)").slug
  end

  test "a name already used in the store gets a numbered slug" do
    first = product("Linen Shirt")
    second = product("Linen Shirt")
    third = product("Linen Shirt")

    assert_equal %w[linen-shirt linen-shirt-2 linen-shirt-3], [first, second, third].map(&:slug)
  end

  test "slugs are unique per store, not across stores" do
    ours = product("Linen Shirt")
    theirs = product("Linen Shirt", store: @other_store, category: Category.create!(name: "Shirts", organization: @other_store))

    assert_equal ours.slug, theirs.slug
  end

  test "renaming a product keeps its address" do
    shirt = product("Linen Shirt")
    shirt.update!(name: "Summer Linen Shirt")

    assert_equal "linen-shirt", shirt.reload.slug
  end

  test "a changed slug keeps the old one findable for redirects" do
    shirt = product("Linen Shirt")
    shirt.update!(slug: "summer-linen-shirt")

    assert_equal shirt, @store.products.friendly.find("linen-shirt")
    assert_equal shirt, @store.products.friendly.find("summer-linen-shirt")
  end

  test "a product is still found by its id" do
    shirt = product("Linen Shirt")

    assert_equal shirt, @store.products.friendly.find(shirt.id.to_s)
  end

  test "API URLs still address records by id" do
    shirt = product("Linen Shirt")

    assert_equal shirt.id.to_s, shirt.to_param
    assert_equal categories(:clothing).id.to_s, categories(:clothing).to_param
  end

  test "a new record named like an existing one gets the next free slug" do
    # The fixture category already has the slug "clothing".
    assert_equal "clothing-2", Category.create!(name: "Clothing", organization: @store).slug
  end

  test "categories get slugs the same way" do
    shirts = Category.create!(name: "Shirts & Tops", organization: @store)
    again = Category.create!(name: "Shirts & Tops", organization: @store)
    shirts.update!(name: "Shirts")

    assert_equal %w[shirts-tops shirts-tops-2], [shirts.reload.slug, again.slug]
  end
end
