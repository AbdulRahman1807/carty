# frozen_string_literal: true

require "test_helper"

module Ai
  class ProductDocumentBuilderTest < ActiveSupport::TestCase
    setup do
      @org = organizations(:default)
      @parent_category = Category.create!(name: "Men's Apparel", organization: @org)
      @child_category = Category.create!(name: "Linen Shirts", parent: @parent_category, organization: @org)

      @product = Product.create!(
        name: "  Classic   Breeze   Linen Shirt \n",
        description: "A lightweight,   breathable linen shirt\nperfect for warm summers.  ",
        status: "active",
        organization: @org,
        category: @child_category,
        variants_attributes: [
          { name: "White - M", sku: "LINEN-WHT-M", price: 1999.00, stock: 15, is_active: true },
          { name: "Navy - L", sku: "LINEN-NVY-L", price: 2199.00, stock: 8, is_active: true },
          { name: "Archived - S", sku: "LINEN-ARC-S", price: 999.00, stock: 0, is_active: false },
        ],
        product_attributes_attributes: [
          { key: "Material", value: "100% French Linen" },
          { key: "Fit", value: "Relaxed Fit" },
          { key: "Sleeve", value: "Short Sleeve" },
        ]
      )
    end

    test "builds deterministic normalized document for an active product" do
      doc_1 = ProductDocumentBuilder.build(@product)
      doc_2 = ProductDocumentBuilder.build(@product)

      assert_equal doc_1, doc_2, "Document construction must be completely deterministic"
      assert_includes doc_1, "Title: Classic Breeze Linen Shirt"
      assert_includes doc_1, "Category: Men's Apparel > Linen Shirts"
      assert_includes doc_1, "Description: A lightweight, breathable linen shirt perfect for warm summers."
      assert_includes doc_1, "Attributes: Fit: Relaxed Fit; Material: 100% French Linen; Sleeve: Short Sleeve"
      assert_includes doc_1, "Variants: Navy - L, White - M"
    end

    test "normalizes excessive whitespace, tabs, and newlines in all textual fields" do
      doc = ProductDocumentBuilder.build(@product)

      assert_not_includes doc, "  ", "Document should not contain double spaces"
      assert_not_includes doc, "\t", "Document should not contain raw tabs"
      assert_equal "Title: Classic Breeze Linen Shirt", doc.lines.first.strip
    end

    test "strictly excludes prices, stock counts, and sensitive customer data" do
      doc = ProductDocumentBuilder.build(@product)

      assert_not_includes doc, "1999"
      assert_not_includes doc, "2199"
      assert_not_includes doc, "15"
      assert_not_includes doc, "stock"
      assert_not_includes doc, "price"
      assert_not_includes doc, "password"
      assert_not_includes doc, "secret"
    end

    test "excludes inactive variants from the variant descriptors list" do
      doc = ProductDocumentBuilder.build(@product)

      assert_includes doc, "Navy - L"
      assert_includes doc, "White - M"
      assert_not_includes doc, "Archived - S", "Inactive variants must not be included in embedding text"
    end

    test "handles category hierarchies with multiple parent levels" do
      grandparent = Category.create!(name: "Fashion & Lifestyle", organization: @org)
      parent = Category.create!(name: "Men", parent: grandparent, organization: @org)
      leaf = Category.create!(name: "Casual Shirts", parent: parent, organization: @org)

      product = Product.create!(
        name: "Hierarchy Shirt",
        status: "active",
        organization: @org,
        category: leaf,
        variants_attributes: [{ name: "Standard", sku: "HIER-001", price: 100, stock: 5 }]
      )

      doc = ProductDocumentBuilder.build(product)
      assert_includes doc, "Category: Fashion & Lifestyle > Men > Casual Shirts"
    end

    test "handles missing optional fields gracefully without throwing errors" do
      minimal_product = Product.create!(
        name: "Minimal Product",
        description: nil,
        status: "active",
        organization: @org,
        category: @parent_category,
        variants_attributes: [{ name: "Standard", sku: "MIN-001", price: 50, stock: 1 }]
      )

      doc = ProductDocumentBuilder.build(minimal_product)
      assert_not_nil doc
      assert_includes doc, "Title: Minimal Product"
      assert_includes doc, "Category: Men's Apparel"
      assert_not_includes doc, "Description:"
      assert_not_includes doc, "Attributes:"
    end

    test "sorts product attributes alphabetically by key and value deterministically" do
      @product.product_attributes.destroy_all
      @product.product_attributes.create!(key: "Zinc", value: "High")
      @product.product_attributes.create!(key: "Color", value: "Cobalt Blue")
      @product.product_attributes.create!(key: "Color", value: "Aqua")
      @product.product_attributes.create!(key: "Brand", value: "Carty Essentials")

      doc = ProductDocumentBuilder.build(@product.reload)
      expected_order = "Attributes: Brand: Carty Essentials; Color: Aqua; Color: Cobalt Blue; Zinc: High"
      assert_includes doc, expected_order
    end

    test "source_hash produces stable SHA256 hex digest for identical documents" do
      hash_1 = ProductDocumentBuilder.source_hash(@product)
      hash_2 = ProductDocumentBuilder.source_hash(@product)

      assert_not_nil hash_1
      assert_equal 64, hash_1.length, "SHA256 hash must be 64 hexadecimal characters"
      assert_equal hash_1, hash_2
    end

    test "source_hash changes when relevant product content is modified" do
      original_hash = ProductDocumentBuilder.source_hash(@product)

      # 1. Name change changes hash
      @product.update!(name: "Updated Breeze Linen Shirt")
      new_hash = ProductDocumentBuilder.source_hash(@product)
      assert_not_equal original_hash, new_hash

      # 2. Description change changes hash
      another_hash = new_hash
      @product.update!(description: "Updated description text with new details.")
      assert_not_equal another_hash, ProductDocumentBuilder.source_hash(@product)
    end

    test "source_hash does NOT change when only price or stock is modified" do
      original_hash = ProductDocumentBuilder.source_hash(@product)

      variant = @product.variants.first
      variant.update!(price: 4999.00, stock: 100)

      unmodified_hash = ProductDocumentBuilder.source_hash(@product.reload)
      assert_equal original_hash, unmodified_hash, "Price and stock changes must not invalidate embedding hashes"
    end

    test "rejects inactive and archived products as ineligible" do
      @product.update!(status: "inactive")

      assert_not ProductDocumentBuilder.eligible?(@product)
      assert_nil ProductDocumentBuilder.build(@product)
      assert_nil ProductDocumentBuilder.source_hash(@product)

      assert_raises ProductDocumentBuilder::IneligibleProductError do
        ProductDocumentBuilder.build!(@product)
      end

      @product.update!(status: "archived")
      assert_not ProductDocumentBuilder.eligible?(@product)
      assert_nil ProductDocumentBuilder.build(@product)
    end

    test "Product model convenience methods and metadata invariants integrate seamlessly" do
      assert_equal ProductDocumentBuilder.build(@product), @product.to_embedding_document
      assert_equal ProductDocumentBuilder.source_hash(@product), @product.calculate_embedding_source_hash

      # Initially never embedded
      assert @product.never_embedded?
      assert @product.embedding_eligible?
      assert_not @product.embedding_synced?
      assert @product.embedding_stale?

      # When synced with matching hash, non-nil embedding, and embedded_at
      @product.embedding = Array.new(384) { 0.1 }
      @product.embedding_source_hash = @product.calculate_embedding_source_hash
      @product.embedding_model = ::Ai::EmbeddingProvider.current.model_id
      @product.embedded_at = Time.current

      assert_not @product.never_embedded?
      assert @product.embedding_synced?
      assert_not @product.embedding_stale?

      # If title changes, hash changes -> becomes stale
      @product.name = "Brand New Name"
      assert_not @product.embedding_synced?
      assert @product.embedding_stale?

      # If status changes to inactive -> no longer eligible
      @product.status = "inactive"
      assert_not @product.embedding_eligible?
      assert_not @product.embedding_synced?
    end

    test "strips HTML tags and non-breaking spaces from description and textual fields" do
      @product.update!(
        description: "<p>A <strong>luxurious</strong> linen shirt.<br>&nbsp;Crafted with care.</p>"
      )

      doc = ProductDocumentBuilder.build(@product.reload)
      assert_includes doc, "Description: A luxurious linen shirt. Crafted with care."
      assert_not_includes doc, "<p>"
      assert_not_includes doc, "<strong>"
      assert_not_includes doc, "<br>"
      assert_not_includes doc, "&nbsp;"
    end

    test "truncates unusually long descriptions to MAX_DESCRIPTION_LENGTH" do
      long_desc = "A" * 6000
      @product.update!(description: long_desc)

      doc = ProductDocumentBuilder.build(@product.reload)
      desc_line = doc.lines.find { |l| l.start_with?("Description:") }

      assert_not_nil desc_line
      # "Description: " is 13 chars + 4000 chars = 4013
      assert_equal 13 + ProductDocumentBuilder::MAX_DESCRIPTION_LENGTH, desc_line.strip.length
    end

    test "handles corrupt cyclic parent category relationships without infinite loop" do
      cat_a = Category.create!(name: "Cycle A", organization: @org)
      cat_b = Category.create!(name: "Cycle B", parent: cat_a, organization: @org)

      # Introduce corrupt cycle
      cat_a.update_column(:parent_id, cat_b.id)

      cycle_product = Product.create!(
        name: "Cycle Safe Shirt",
        status: "active",
        organization: @org,
        category: cat_b,
        variants_attributes: [{ name: "Standard", sku: "CYC-001", price: 100, stock: 5 }]
      )

      doc = ProductDocumentBuilder.build(cycle_product)
      assert_not_nil doc
      assert_includes doc, "Category: Cycle A > Cycle B"
    end

    test "batch_scope preloads associations and avoids N+1 queries" do
      scope = ProductDocumentBuilder.batch_scope
      assert_includes scope.includes_values, :category
      assert_includes scope.includes_values, :product_attributes
      assert_includes scope.includes_values, :variants

      batch_products = ProductDocumentBuilder.batch_scope(Product.where(id: @product.id))
      assert_equal 1, batch_products.count
      doc = ProductDocumentBuilder.build(batch_products.first)
      assert_equal @product.to_embedding_document, doc
    end
  end
end
