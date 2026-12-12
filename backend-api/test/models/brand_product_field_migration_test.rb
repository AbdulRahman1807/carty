# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261212100100_backfill_brand_product_field").to_s

# The data migration that turns the "brand" specifications stores already have into a Brand field.
class BrandProductFieldMigrationTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
  end

  def product(org: @org)
    Product.create!(name: "Item #{SecureRandom.hex(3)}", organization: org, status: "draft")
  end

  # Rows as they could already be in the database: written without the model's tidying.
  def raw_spec(product, key, value)
    insert = "INSERT INTO product_attributes (product_id, key, value, created_at, updated_at) VALUES (?, ?, ?, now(), now()) RETURNING id"
    ProductAttribute.find(ProductAttribute.connection.select_value(ProductAttribute.sanitize_sql_array([insert, product.id, key, value])))
  end

  def migrate = ActiveRecord::Migration.suppress_messages { BackfillBrandProductField.new.up }

  test "one Brand pick list per store, with variants merged into the most common spelling" do
    other = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(4)}")
    rows = [
      raw_spec(product, "brand", "ACME"),
      raw_spec(product, "Brand", "Acme"),
      raw_spec(product, " BRAND ", "  Acme "),
      raw_spec(product, "Brand", "Zed   Works"),
    ]
    theirs = raw_spec(product(org: other), "brand", "acme")

    migrate

    field = ProductField.find_by!(org_id: @org.id)
    assert_equal ["brand", "Brand", "pick_list", true, true], field.values_at(:key, :label, :kind, :filterable, :all_products)
    assert_equal ["Acme", "Zed Works"], field.choices
    linked = rows.map(&:reload)
    assert_equal(([["Brand", "Acme"]] * 3) + [["Brand", "Zed Works"]], linked.map { |row| row.values_at(:key, :value) })
    assert_equal([field.id] * 4, linked.map(&:product_field_id))
    assert_equal ["acme"], ProductField.find_by!(org_id: other.id).choices
    assert_equal "acme", theirs.reload.value
  end

  test "with a tie the spelling written first wins" do
    first = raw_spec(product, "brand", "zed")
    raw_spec(product, "brand", "ZED")

    migrate

    assert_equal ["zed"], ProductField.find_by!(org_id: @org.id).choices
    assert_equal "zed", first.reload.value
  end

  test "a product's second brand row and every other specification are left as they are" do
    item = product
    first = raw_spec(item, "Brand", "Acme")
    second = raw_spec(item, "brand", "Zed")
    other = raw_spec(item, "Material ", " Cotton  blend")
    blank = raw_spec(product, "brand", "   ")

    migrate

    assert_not_nil first.reload.product_field_id
    assert_equal [nil, "brand", "Zed"], second.reload.values_at(:product_field_id, :key, :value)
    assert_equal [nil, "Material ", " Cotton  blend"], other.reload.values_at(:product_field_id, :key, :value)
    assert_nil blank.reload.product_field_id
  end

  test "a store with no brands gets no field" do
    raw_spec(product, "Material", "Cotton")

    migrate

    assert_empty ProductField.where(org_id: @org.id)
  end

  test "running it again adds nothing, and rolling back leaves the rows as they are" do
    row = raw_spec(product, "brand", "Acme")

    migrate
    ActiveRecord::Migration.suppress_messages { BackfillBrandProductField.new.down }
    migrate

    assert_equal 1, ProductField.where(org_id: @org.id).count
    assert_equal ["Brand", "Acme"], row.reload.values_at(:key, :value)
  end

  test "linking a brand leaves the text the assistant indexes unchanged when the spelling already matched" do
    item = products(:tshirt)
    raw_spec(item, "Brand", "Acme")
    before = Ai::ProductDocumentBuilder.build(item.reload)

    migrate

    assert_includes before, "Brand: Acme"
    assert_equal before, Ai::ProductDocumentBuilder.build(item.reload)
  end
end
