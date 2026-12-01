# frozen_string_literal: true

require "test_helper"

class Api::V1::Admin::ProductCsvControllersTest < ActionDispatch::IntegrationTest
  setup do
    @staff = users(:staff)
  end

  def csv_upload(text)
    Rack::Test::UploadedFile.new(StringIO.new(text), "text/csv", original_filename: "products.csv")
  end

  def import(text, preview:, user: @staff)
    post api_v1_admin_product_import_url, params: { file: csv_upload(text), preview: preview }, headers: auth_headers_for(user)
  end

  NEW_PRODUCT = "Handle,Title,Category,Variant SKU,Variant price,Variant stock\nmug,Mug,Kitchen,MUG-1,250,8\n"

  test "the store team downloads the catalogue as a CSV file" do
    get api_v1_admin_product_export_url, headers: auth_headers_for(@staff)

    assert_response :success
    assert_equal "text/csv", response.media_type
    assert_match(/attachment; filename="products-\d{4}-\d{2}-\d{2}\.csv"/, response.headers["Content-Disposition"])
    assert_includes response.body, "classic-tee"
  end

  test "customers can't export or import" do
    get api_v1_admin_product_export_url, headers: auth_headers_for(users(:customer))
    assert_response :forbidden

    import(NEW_PRODUCT, preview: false, user: users(:customer))
    assert_response :forbidden
    assert_not Product.exists?(slug: "mug")
  end

  test "a preview reports what would change, then the import saves it" do
    import(NEW_PRODUCT, preview: true)
    assert_response :success
    assert_equal({ "ok" => true, "summary" => { "products_created" => 1, "variants_created" => 1, "categories_created" => 1 }, "error_count" => 0, "errors" => [] },
                 response.parsed_body["data"])
    assert_not Product.exists?(slug: "mug")

    import(NEW_PRODUCT, preview: false)
    assert_response :success
    assert_equal "Mug", Product.find_by!(slug: "mug").name
  end

  test "an import with errors saves nothing and lists them" do
    text = "#{NEW_PRODUCT}cup,Cup,Kitchen,CUP-1,free,3\n"

    import(text, preview: true)
    assert_response :success
    assert_equal false, response.parsed_body.dig("data", "ok")

    import(text, preview: false)
    assert_response :unprocessable_content
    assert_equal [{ "row" => 3, "message" => "Variant price \"free\" isn't a price. Write it like 1299 or 1299.50." }], response.parsed_body.dig("data", "errors")
    assert_not Product.exists?(slug: "mug")
  end

  test "an import without a file is refused" do
    post api_v1_admin_product_import_url, params: { preview: true }, headers: auth_headers_for(@staff)

    assert_response :bad_request
  end
end
