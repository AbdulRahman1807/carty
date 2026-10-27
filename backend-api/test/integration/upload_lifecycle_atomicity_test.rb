# frozen_string_literal: true

require "test_helper"

class UploadLifecycleAtomicityTest < ActionDispatch::IntegrationTest
  setup do
    @org = Organization.current_store
    @admin = User.create!(
      organization: @org,
      email_address: "admin_uploader_#{SecureRandom.hex(4)}@example.com",
      name: "Admin Uploader",
      password: "password123",
      role: :admin
    )
    @token = JsonWebToken.encode(user_id: @admin.id, org_id: @org.id, role: @admin.role, auth_time: Time.current.to_i)
    @headers = {
      "Authorization" => "Bearer #{@token}",
      "Accept" => "application/json"
    }

    @category = Category.create!(name: "Test Category", organization: @org)

    # Standard valid 1x1 JPEG fixture bytes
    @valid_jpeg_bytes = [
      0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00,
      0xFF, 0xDB, 0x00, 0x43, 0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, 0x09, 0x08, 0x0A, 0x0C,
      0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, 0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20,
      0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, 0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27,
      0x39, 0x3D, 0x38, 0x32, 0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01,
      0x11, 0x00, 0xFF, 0xC4, 0x00, 0x1F, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0xFF, 0xDA, 0x00, 0x08, 0x01,
      0x01, 0x00, 0x00, 0x3F, 0x00, 0x7F, 0x00, 0xFF, 0xD9
    ].pack("C*")
  end

  test "product creation with invalid image fails with 422 without creating product or orphaned blob" do
    temp_invalid = Tempfile.new(["malicious", ".jpg"])
    temp_invalid.write("<script>alert('pwned')</script>")
    temp_invalid.rewind
    uploaded_invalid = fixture_file_upload(temp_invalid.path, "image/jpeg")

    initial_product_count = Product.count
    initial_blob_count = ActiveStorage::Blob.count

    post api_v1_products_url,
         params: {
           product: {
             name: "Failed Image Product",
             category_id: @category.id,
             status: "active",
             variants_attributes: [{ name: "Def", sku: "FAIL-IMG-001", price: 100, stock: 5 }],
             images: [uploaded_invalid]
           }
         },
         headers: @headers

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
    assert json["error"].to_s.downcase.include?("failed file validation") || json["error"].to_s.downcase.include?("image")

    assert_equal initial_product_count, Product.count, "Product record must not be created"
    assert_equal initial_blob_count, ActiveStorage::Blob.count, "No orphaned Active Storage blob must be created"
  end

  test "multiple-file upload with one valid and one invalid image fails atomically with zero persisted blobs" do
    temp_valid = Tempfile.new(["good", ".jpg"])
    temp_valid.binmode; temp_valid.write(@valid_jpeg_bytes); temp_valid.rewind
    uploaded_valid = fixture_file_upload(temp_valid.path, "image/jpeg")

    temp_invalid = Tempfile.new(["bad", ".png"])
    temp_invalid.write("<script>alert('exploit')</script>")
    temp_invalid.rewind
    uploaded_invalid = fixture_file_upload(temp_invalid.path, "image/png")

    initial_product_count = Product.count
    initial_blob_count = ActiveStorage::Blob.count

    post api_v1_products_url,
         params: {
           product: {
             name: "Multi-file Partial Failure",
             category_id: @category.id,
             status: "active",
             variants_attributes: [{ name: "Def", sku: "MULTI-FAIL-001", price: 50, stock: 2 }],
             images: [uploaded_valid, uploaded_invalid]
           }
         },
         headers: @headers

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_equal false, json["success"]
    assert json["error"].to_s.downcase.include?("failed file validation")

    assert_equal initial_product_count, Product.count, "Product must not be created on partial upload failure"
    assert_equal initial_blob_count, ActiveStorage::Blob.count, "Valid file must NOT be orphaned as a dangling blob on partial upload failure"
  end

  test "product update with invalid image rolls back and preserves existing images and attributes" do
    # 1. Create product with a valid image
    temp_valid = Tempfile.new(["orig", ".jpg"])
    temp_valid.binmode; temp_valid.write(@valid_jpeg_bytes); temp_valid.rewind
    uploaded_valid = fixture_file_upload(temp_valid.path, "image/jpeg")

    product = Product.create!(
      organization: @org,
      category: @category,
      name: "Original Name",
      status: "active",
      variants_attributes: [{ name: "Def", sku: "ORIG-SKU-001", price: 100, stock: 5 }]
    )
    product.images.attach(uploaded_valid)
    product.save!
    product.reload
    assert_equal 1, product.images.count
    original_attachment_id = product.images.first.id

    # 2. Attempt update with name change, delete_image_ids, and an invalid image
    temp_invalid = Tempfile.new(["bad", ".jpg"])
    temp_invalid.write("<script>alert('bad')</script>")
    temp_invalid.rewind
    uploaded_invalid = fixture_file_upload(temp_invalid.path, "image/jpeg")

    patch api_v1_product_url(product),
          params: {
            product: {
              name: "New Should-Fail Name",
              delete_image_ids: [original_attachment_id],
              images: [uploaded_invalid]
            }
          },
          headers: @headers

    assert_response :unprocessable_entity
    product.reload

    # Invariant: Original name and original attachment must be preserved by transaction rollback
    assert_equal "Original Name", product.name, "Name must not be modified on failed update"
    assert_equal 1, product.images.count, "Original image count must remain intact"
    assert product.images.attachments.exists?(id: original_attachment_id), "Original attachment must not be purged on failed update"
  end

  test "category update preserves existing image when replacement image is invalid" do
    temp_valid = Tempfile.new(["orig_cat", ".jpg"])
    temp_valid.binmode; temp_valid.write(@valid_jpeg_bytes); temp_valid.rewind
    uploaded_valid = fixture_file_upload(temp_valid.path, "image/jpeg")

    category = Category.create!(name: "Original Category", organization: @org, image: uploaded_valid)
    assert category.image.attached?
    orig_blob_id = category.image.blob_id

    temp_invalid = Tempfile.new(["bad_cat", ".jpg"])
    temp_invalid.write("<script>alert('bad')</script>")
    temp_invalid.rewind
    uploaded_invalid = fixture_file_upload(temp_invalid.path, "image/jpeg")

    patch api_v1_category_url(category),
          params: {
            category: {
              name: "Renamed Category",
              image: uploaded_invalid
            }
          },
          headers: @headers

    assert_response :unprocessable_entity
    category.reload

    assert_equal "Original Category", category.name
    assert category.image.attached?
    assert_equal orig_blob_id, category.image.blob_id, "Original category image blob must remain attached"
  end
end
