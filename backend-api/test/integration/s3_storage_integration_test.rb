require "test_helper"
require "net/http"

# Exercises the `amazon` (S3-compatible) Active Storage service against a REAL S3 server.
# Skipped unless S3_INTEGRATION=1 and the AWS_* / ACTIVE_STORAGE_BUCKET / AWS_S3_ENDPOINT env
# vars point at one. Locally (free, no cloud account):
#
#   docker run -d --name carty-minio-test --network e-commerce_ecommerce_network \
#     -e MINIO_ROOT_USER=carty-local-test -e MINIO_ROOT_PASSWORD=carty-local-test-secret \
#     -e MINIO_DEFAULT_BUCKETS=carty-test-bucket bitnamilegacy/minio:latest
#   docker compose exec -e S3_INTEGRATION=1 -e AWS_ACCESS_KEY_ID=carty-local-test \
#     -e AWS_SECRET_ACCESS_KEY=carty-local-test-secret -e ACTIVE_STORAGE_BUCKET=carty-test-bucket \
#     -e AWS_S3_ENDPOINT=http://carty-minio-test:9000 -e AWS_REGION=us-east-1 -e RAILS_ENV=test \
#     backend bin/rails test test/integration/s3_storage_integration_test.rb
class S3StorageIntegrationTest < ActionDispatch::IntegrationTest
  JPEG = [
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00,
    0xFF, 0xDB, 0x00, 0x43, 0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, 0x09, 0x08, 0x0A, 0x0C,
    0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, 0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20,
    0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, 0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27,
    0x39, 0x3D, 0x38, 0x32, 0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01,
    0x11, 0x00, 0xFF, 0xC4, 0x00, 0x1F, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0xFF, 0xDA, 0x00, 0x08, 0x01,
    0x01, 0x00, 0x00, 0x3F, 0x00, 0x7F, 0x00, 0xFF, 0xD9,
  ].pack("C*")

  setup do
    skip "set S3_INTEGRATION=1 with a reachable S3-compatible endpoint to run" unless ENV["S3_INTEGRATION"] == "1"

    @s3 = ActiveStorage::Blob.services.fetch("amazon")
    @created_keys = []
  end

  teardown do
    Array(@created_keys).each { |k| @s3.delete(k) rescue nil }
  end

  def http_get(url)
    Net::HTTP.get_response(URI(url))
  end

  test "service-level upload, existence, download, range read and delete" do
    key = "integration/#{SecureRandom.hex(8)}"
    @created_keys << key
    data = "carty-s3-#{SecureRandom.hex(16)}"

    @s3.upload(key, StringIO.new(data), checksum: OpenSSL::Digest::MD5.base64digest(data))
    assert @s3.exist?(key)
    assert_equal data, @s3.download(key)
    assert_equal data[0, 5], @s3.download_chunk(key, 0...5)

    @s3.delete(key)
    assert_not @s3.exist?(key)
  end

  test "upload with a wrong checksum is rejected by the server (integrity check is enforced)" do
    key = "integration/#{SecureRandom.hex(8)}"
    @created_keys << key
    assert_raises(ActiveStorage::IntegrityError) do
      @s3.upload(key, StringIO.new("real bytes"), checksum: OpenSSL::Digest::MD5.base64digest("other bytes"))
    end
    assert_not @s3.exist?(key)
  end

  test "objects are private: unsigned GET is denied, signed expiring URL works" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(JPEG), filename: "p.jpg", content_type: "image/jpeg", service_name: "amazon")
    @created_keys << blob.key

    unsigned = "#{ENV.fetch('AWS_S3_ENDPOINT')}/#{ENV.fetch('ACTIVE_STORAGE_BUCKET')}/#{blob.key}"
    assert_equal "403", http_get(unsigned).code, "bucket must not be publicly readable"

    signed = @s3.url(blob.key, expires_in: 5.minutes, filename: blob.filename, disposition: :inline, content_type: blob.content_type)
    response = http_get(signed)
    assert_equal "200", response.code
    assert_equal JPEG.b, response.body.b
  end

  test "purging a blob deletes the object from the bucket" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("to-delete"), filename: "d.txt", service_name: "amazon")
    key = blob.key
    assert @s3.exist?(key)
    blob.purge
    assert_not @s3.exist?(key)
  end

  test "storage:migrate moves existing local files to S3 and keeps them readable" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(JPEG), filename: "legacy.jpg", content_type: "image/jpeg", service_name: "test")
    @created_keys << blob.key

    result = StorageMigration.new(from: "test", to: "amazon").run
    assert_equal 0, result[:failed]

    blob.reload
    assert_equal "amazon", blob.service_name
    assert @s3.exist?(blob.key)
    assert_equal JPEG.b, blob.download.b
    assert ActiveStorage::Blob.services.fetch("test").exist?(blob.key), "local copy kept as a fallback"
  end

  test "product image uploaded through the admin API lands in S3 and is served via a signed redirect" do
    org = organizations(:default)
    admin = users(:admin)
    category = Category.create!(name: "S3 Cat #{SecureRandom.hex(3)}", organization: org)
    original_service = ActiveStorage::Blob.service
    ActiveStorage::Blob.service = @s3

    file = Tempfile.new(["s3-product", ".jpg"]).tap { |f| f.binmode; f.write(JPEG); f.rewind }
    post api_v1_products_url,
         params: { product: { name: "S3 Product", category_id: category.id, status: "active",
                              variants_attributes: [{ name: "Default", sku: "S3-#{SecureRandom.hex(4)}", price: 100, stock: 3 }],
                              images: [fixture_file_upload(file.path, "image/jpeg")], } },
         headers: auth_headers_for(admin)
    assert_response :success, response.body

    product = Product.order(:created_at).last
    attachment_blob = product.images.first.blob
    @created_keys << attachment_blob.key
    assert_equal "amazon", attachment_blob.service_name
    assert @s3.exist?(attachment_blob.key)

    get Rails.application.routes.url_helpers.rails_blob_path(product.images.first, only_path: true)
    assert_response :redirect
    assert_equal JPEG.b, http_get(response.location).body.b
  ensure
    ActiveStorage::Blob.service = original_service if original_service
  end
end
