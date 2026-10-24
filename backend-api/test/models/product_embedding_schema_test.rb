# frozen_string_literal: true

require "test_helper"

class ProductEmbeddingSchemaTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @category = categories(:clothing)
  end

  test "product table has nullable embedding column with vector(1536) type" do
    column = Product.columns.find { |c| c.name == "embedding" }
    assert_not_nil column, "Product must have an embedding column"
    assert_equal :vector, column.type
    assert_equal 1536, column.limit
    assert column.null, "Embedding column must be nullable"
  end

  test "product table has nullable embedding_source_hash and embedded_at metadata columns" do
    hash_col = Product.columns.find { |c| c.name == "embedding_source_hash" }
    assert_not_nil hash_col
    assert_equal :string, hash_col.type
    assert hash_col.null, "embedding_source_hash must be nullable"

    at_col = Product.columns.find { |c| c.name == "embedded_at" }
    assert_not_nil at_col
    assert_equal :datetime, at_col.type
    assert at_col.null, "embedded_at must be nullable"
  end

  test "existing products remain valid with null embedding metadata" do
    product = Product.create!(
      name: "Schema Baseline Product",
      description: "Verifying null embedding metadata defaults",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [
        { name: "Default Variant", sku: "VEC-BASE-001", price: 1999.00, stock: 10, is_active: true }
      ]
    )

    assert_nil product.embedding
    assert_nil product.embedding_source_hash
    assert_nil product.embedded_at
    assert product.valid?
    assert product.embedding_stale?
  end

  test "embedding column stores and retrieves a 1536-dimensional vector array" do
    # Generate deterministic 1536-dim vector float values
    vector_data = Array.new(1536) { |i| (i * 0.001).round(4) }

    product = Product.create!(
      name: "Vector Storage Product",
      description: "Verifying 1536-dim array persistence",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [
        { name: "Standard", sku: "VEC-DIM-1536", price: 1299.00, stock: 5, is_active: true }
      ]
    )

    product.update!(
      embedding: vector_data,
      embedding_source_hash: "mock-hash-12345",
      embedded_at: Time.current
    )

    reloaded = Product.find(product.id)
    assert_kind_of Array, reloaded.embedding
    assert_equal 1536, reloaded.embedding.length
    assert_in_delta vector_data.first, reloaded.embedding.first, 0.0001
    assert_in_delta vector_data.last, reloaded.embedding.last, 0.0001
    assert_equal "mock-hash-12345", reloaded.embedding_source_hash
    assert_not_nil reloaded.embedded_at
  end

  test "cosine HNSW index exists on products embedding column" do
    indexes = ActiveRecord::Base.connection.indexes(:products)
    cosine_index = indexes.find { |idx| idx.name == "index_products_on_embedding_cosine" }

    assert_not_nil cosine_index, "HNSW cosine index must exist on products table"
    assert_equal ["embedding"], cosine_index.columns
    assert_equal "hnsw", cosine_index.using.to_s
    assert_equal :vector_cosine_ops, cosine_index.opclasses
  end

  test "vector type enforces exact 1536 dimensions and raises ArgumentError on dimension mismatch" do
    product = Product.create!(
      name: "Dimension Test Product",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Var", sku: "DIM-ERR", price: 10, stock: 1 }]
    )

    # 10 dimensions instead of 1536
    invalid_array = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0]

    error = assert_raises ArgumentError do
      product.update!(embedding: invalid_array)
    end
    assert_match(/1536 dimensions/i, error.message)
  end

  test "vector type enforces numeric elements and rejects non-numeric inputs" do
    product = Product.create!(
      name: "Non Numeric Test Product",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Var", sku: "NUM-ERR", price: 10, stock: 1 }]
    )

    invalid_array = Array.new(1536) { "invalid_number" }

    error = assert_raises ArgumentError do
      product.update!(embedding: invalid_array)
    end
    assert_match(/numeric/i, error.message)
  end

  test "vector type validates string vector representations and rejects malformed strings" do
    product = Product.create!(
      name: "String Vector Test Product",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Var", sku: "STR-ERR", price: 10, stock: 1 }]
    )

    error = assert_raises ArgumentError do
      product.update!(embedding: "not_a_vector_at_all")
    end
    assert_match(/malformed vector string/i, error.message)

    # Wrong dimensions in string
    dim_error = assert_raises ArgumentError do
      product.update!(embedding: "[0.1, 0.2, 0.3]")
    end
    assert_match(/1536 dimensions/i, dim_error.message)
  end

  test "vector type registration is preserved across database connection reconnects" do
    type_before = Product.type_for_attribute("embedding")
    assert_equal :vector, type_before.type

    # Force connection reconnect
    ActiveRecord::Base.connection.reconnect!

    type_after = Product.type_for_attribute("embedding")
    assert_equal :vector, type_after.type
    assert_equal 1536, type_after.limit
  end
end
