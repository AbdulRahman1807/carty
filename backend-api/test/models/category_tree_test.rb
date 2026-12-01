# frozen_string_literal: true

require "test_helper"

# Walking down the category tree: a category page and a category coupon cover everything under it.
class CategoryTreeTest < ActiveSupport::TestCase
  setup do
    @store = organizations(:default)
    @clothing = categories(:clothing)
    @shirts = Category.create!(org_id: @store.id, name: "Shirts", parent: @clothing)
    @linen = Category.create!(org_id: @store.id, name: "Linen", parent: @shirts)
    @summer = Category.create!(org_id: @store.id, name: "Summer", parent: @linen)
    @shoes = Category.create!(org_id: @store.id, name: "Shoes", parent: @clothing)
    @kitchen = Category.create!(org_id: @store.id, name: "Kitchen")
  end

  test "a category and every category under it, at any depth" do
    assert_equal [@clothing, @shirts, @linen, @summer, @shoes].map(&:id).sort, @clothing.self_and_descendant_ids.sort
    assert_equal [@shirts, @linen, @summer].map(&:id).sort, @shirts.self_and_descendant_ids.sort
    assert_equal [@summer.id], @summer.self_and_descendant_ids
  end

  test "several categories give the combined tree, without repeats" do
    ids = Category.with_descendant_ids([@clothing.id, @shirts.id, @kitchen.id])

    assert_equal [@clothing, @shirts, @linen, @summer, @shoes, @kitchen].map(&:id).sort, ids.sort
    assert_equal [], Category.with_descendant_ids([])
    assert_equal [], Category.with_descendant_ids(["", nil, 0])
  end

  test "a parent loop can't make the walk run forever" do
    @clothing.update_columns(parent_id: @summer.id)

    assert_equal [@clothing, @shirts, @linen, @summer, @shoes].map(&:id).sort, @shirts.self_and_descendant_ids.sort
  end
end
