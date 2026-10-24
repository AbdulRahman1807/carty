# frozen_string_literal: true

require "test_helper"

class ProductEmbeddingCallbacksTest < ActiveJob::TestCase
  setup do
    @org = organizations(:default)
    @category = categories(:clothing)
  end

  test "creating an active product enqueues GenerateProductEmbeddingJob" do
    assert_enqueued_with(job: GenerateProductEmbeddingJob) do
      Product.create!(
        name: "New Active T-Shirt",
        status: "active",
        organization: @org,
        category: @category,
        variants_attributes: [{ name: "Size M", sku: "TSH-M-01", price: 19.99, stock: 10 }]
      )
    end
  end

  test "creating an inactive product does not enqueue GenerateProductEmbeddingJob" do
    assert_no_enqueued_jobs(only: GenerateProductEmbeddingJob) do
      Product.create!(
        name: "Draft T-Shirt",
        status: "inactive",
        organization: @org,
        category: @category,
        variants_attributes: [{ name: "Size M", sku: "TSH-M-02", price: 19.99, stock: 10 }]
      )
    end
  end

  test "updating relevant product fields enqueues GenerateProductEmbeddingJob" do
    product = Product.create!(
      name: "Existing Hoodie",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Black M", sku: "HD-BLK-M", price: 59.99, stock: 5 }]
    )

    # 1. Name change
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      product.update!(name: "Updated Premium Hoodie")
    end

    # 2. Description change
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      product.update!(description: "Super soft organic cotton fleece.")
    end

    # 3. Category change
    new_cat = Category.create!(name: "Winter Wear", organization: @org)
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      product.update!(category: new_cat)
    end

    # 4. Status change (e.g. active -> inactive)
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      product.update!(status: "inactive")
    end
  end

  test "updating unrelated product fields does not enqueue GenerateProductEmbeddingJob" do
    product = Product.create!(
      name: "Track Jacket",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Standard", sku: "TJ-01", price: 79.99, stock: 15 }]
    )

    assert_no_enqueued_jobs(only: GenerateProductEmbeddingJob) do
      product.update!(average_rating: 4.85, reviews_count: 12)
    end
  end

  test "variant name or active status changes enqueue job, but price/stock changes do not" do
    product = Product.create!(
      name: "Running Shoes",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "Size 10", sku: "RUN-10", price: 120.00, stock: 8, is_active: true }]
    )
    variant = product.variants.first

    # Price and stock changes MUST NOT enqueue job
    assert_no_enqueued_jobs(only: GenerateProductEmbeddingJob) do
      variant.update!(price: 135.00, stock: 12)
    end

    # Variant name change MUST enqueue job
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      variant.update!(name: "Size 10 - Blue Edition")
    end

    # Variant is_active change MUST enqueue job
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      variant.update!(is_active: false)
    end
  end

  test "product attribute changes enqueue job for parent product" do
    product = Product.create!(
      name: "Casual Pants",
      status: "active",
      organization: @org,
      category: @category,
      variants_attributes: [{ name: "32W", sku: "PNT-32", price: 49.99, stock: 10 }]
    )

    # 1. Creating attribute
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      product.product_attributes.create!(key: "Material", value: "Chino Twill")
    end

    attr = product.product_attributes.last

    # 2. Updating attribute value
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      attr.update!(value: "Stretch Chino Twill")
    end

    # 3. Destroying attribute
    assert_enqueued_with(job: GenerateProductEmbeddingJob, args: [product.id]) do
      attr.destroy!
    end
  end

  test "category renaming enqueues job for all active products in that category" do
    cat = Category.create!(name: "Activewear", organization: @org)
    product1 = Product.create!(
      name: "Sports Bra",
      status: "active",
      organization: @org,
      category: cat,
      variants_attributes: [{ name: "S", sku: "SB-S", price: 30, stock: 5 }]
    )
    product2 = Product.create!(
      name: "Yoga Mat",
      status: "active",
      organization: @org,
      category: cat,
      variants_attributes: [{ name: "Std", sku: "YM-01", price: 25, stock: 10 }]
    )

    assert_enqueued_jobs 2, only: GenerateProductEmbeddingJob do
      cat.update!(name: "Performance Activewear")
    end
  end
end
