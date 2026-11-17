require "test_helper"

class CollectionTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @clothing = categories(:clothing)
    @shirts = Category.create!(name: "Shirts #{SecureRandom.hex(2)}", organization: @store, parent: @clothing)
    @shoes = Category.create!(name: "Shoes #{SecureRandom.hex(2)}", organization: @store)
    Product.where(org_id: @store.id).update_all(status: "archived") # start from a known catalogue

    @linen = make_product("Linen Shirt", @shirts, price: 1500, attributes: { "Material" => "Linen" }, created_at: 3.days.ago)
    @tee = make_product("Cotton Tee", @clothing, price: 500, created_at: 40.days.ago)
    @boots = make_product("Boots", @shoes, price: 3000, stock: 0, created_at: 1.day.ago)
    @draft = make_product("Hidden Draft", @clothing, price: 800, status: "draft")
  end

  def make_product(name, category, price:, stock: 5, status: "active", attributes: {}, created_at: Time.current)
    product = Product.new(name: name, category: category, organization: @store, status: status)
    product.variants.build(name: "M", sku: "SKU-#{SecureRandom.hex(4)}", price: price, stock: stock, is_active: true)
    attributes.each { |key, value| product.product_attributes.build(key: key, value: value) }
    product.save!
    product.update_columns(created_at: created_at)
    product
  end

  def automatic(rules, sort_order: "newest")
    Collection.create!(name: "Auto #{SecureRandom.hex(3)}", organization: @store, kind: "automatic", rules: rules, sort_order: sort_order)
  end

  # ------------------------------------------------------------------ basics

  test "the slug comes from the name and stays unique in the store" do
    first = Collection.create!(name: "  Summer   Sale ", organization: @store)
    second = Collection.create!(name: "Summer Sale", organization: @store)

    assert_equal ["Summer Sale", "summer-sale"], [first.name, first.slug]
    assert_equal "summer-sale-2", second.slug
    assert_not Collection.new(name: "X", slug: "Bad Slug!", organization: @store).valid?
  end

  test "rules are cleaned, typed and checked" do
    collection = automatic({ "category_ids" => [@shirts.id.to_s, ""], "min_price" => " 100 ", "added_within_days" => "30",
                             "in_stock_only" => "1", "unknown" => "x", })
    assert_equal({ "category_ids" => [@shirts.id], "min_price" => "100", "added_within_days" => 30, "in_stock_only" => true }, collection.rules)

    invalid = [
      {},
      { "min_price" => "500", "max_price" => "100" },
      { "category_ids" => [Category.maximum(:id) + 100] },
      { "added_within_days" => "500" },
      { "attribute_key" => "Material" },
      { "min_price" => "cheap" },
    ]
    invalid.each do |rules|
      collection = Collection.new(name: "Bad", organization: @store, kind: "automatic", rules: rules, sort_order: "newest")
      assert_not collection.valid?, "#{rules} should be refused"
    end
    assert_not Collection.new(name: "Bad", organization: @store, kind: "automatic", rules: { "min_price" => "1" }, sort_order: "manual").valid?
  end

  # ------------------------------------------------------------------ manual

  test "a manual collection shows its active products in the chosen order, ignoring other stores' ids" do
    other_store = Organization.create!(name: "Other", slug: "other-#{SecureRandom.hex(3)}", is_active: true)
    foreign = Product.new(name: "Foreign", category: Category.create!(name: "F", organization: other_store), organization: other_store)
    foreign.variants.build(name: "M", sku: "F-#{SecureRandom.hex(3)}", price: 1, stock: 1)
    foreign.save!

    collection = Collection.create!(name: "Picks", organization: @store)
    collection.replace_products!([@boots.id, @draft.id, foreign.id, @linen.id, @boots.id])

    assert_equal [@boots, @draft, @linen].map(&:id), collection.collection_products.map(&:product_id), "duplicates and foreign ids dropped"
    assert_equal [@boots, @linen], collection.products_scope.to_a, "drafts are hidden from shoppers"

    collection.update!(sort_order: "price_asc")
    assert_equal [@linen, @boots], collection.products_scope.to_a
  end

  # ------------------------------------------------------------------ automatic

  test "category rules include subcategories" do
    assert_equal [@linen, @tee].to_set, automatic({ "category_ids" => [@clothing.id] }).products_scope.to_set
  end

  test "price, stock, attribute and recency rules must all match" do
    assert_equal [@linen], automatic({ "min_price" => "1000", "in_stock_only" => true }).products_scope.to_a
    assert_equal [@linen], automatic({ "attribute_key" => "material", "attribute_value" => "LINEN" }).products_scope.to_a
    assert_equal [@boots, @linen], automatic({ "added_within_days" => 7 }).products_scope.to_a
  end

  test "best selling counts units in paid orders from the last 90 days" do
    customer = users(:customer)
    sell = lambda do |product, quantity, payment_status: "paid", at: 1.day.ago|
      order = Order.create!(user: customer, organization: @store, shipping_address: "{}")
      order.order_items.create!(product: product, product_variant: product.variants.first, product_name: product.name, price: 1, quantity: quantity, total: quantity)
      order.update_columns(payment_status: payment_status, created_at: at)
    end
    sell.call(@tee, 2)
    sell.call(@boots, 5, payment_status: "unpaid")
    sell.call(@linen, 9, at: 120.days.ago)
    sell.call(@linen, 1)

    ranking = automatic({ "category_ids" => [@clothing.id, @shoes.id] }, sort_order: "best_selling").products_scope.to_a
    assert_equal [@tee, @linen, @boots], ranking
  end
end
