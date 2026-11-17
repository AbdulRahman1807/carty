require "test_helper"

# Uploading product, category and branding images through the API, and serving their versions.
class ImageUploadsTest < ActionDispatch::IntegrationTest
  include TestImages
  include ActiveJob::TestHelper

  setup do
    @store = organizations(:default)
    @owner_headers = auth_headers_for(users(:admin))
    @staff_headers = auth_headers_for(users(:staff))
    @category = categories(:clothing)
  end

  def stored_image(blob)
    vips_image(blob.download)
  end

  # ------------------------------------------------------------------ products and categories

  test "a product photo is stored upright, without EXIF, at most 2400px, and returned with responsive sources" do
    post api_v1_products_url, headers: @staff_headers, params: {
      product: {
        name: "Linen Shirt", category_id: @category.id, status: "active",
        variants_attributes: [{ name: "M", sku: "LIN-#{SecureRandom.hex(3)}", price: 1499, stock: 5 }],
        images: [generated_image_upload(3200, 2400, orientation: 6, camera: "ProbeCam")],
      },
    }
    assert_response :created

    product = Product.find(response.parsed_body.dig("data", "id"))
    file = stored_image(product.images.first.blob)
    assert_equal [1800, 2400], [file.width, file.height]
    assert_empty file.get_fields.grep(/exif|orientation/)

    image = response.parsed_body.dig("data", "images", 0)
    assert_equal [1800, 2400], image.values_at("width", "height")
    assert_match(/ 1600w\z/, image.dig("srcset", "avif"))
    assert_match(/ 1280w\z/, image.dig("srcset", "fallback"))
  end

  test "an unsafe upload is still rejected" do
    file = Tempfile.new(["evil", ".jpg"])
    file.write("<svg onload=alert(1)>#{'x' * 64}</svg>")
    file.rewind
    post api_v1_products_url, headers: @staff_headers, params: {
      product: {
        name: "Evil", category_id: @category.id, status: "active",
        variants_attributes: [{ name: "M", sku: "EVIL-#{SecureRandom.hex(3)}", price: 10, stock: 1 }],
        images: [Rack::Test::UploadedFile.new(file.path, "image/jpeg", true, original_filename: "evil.jpg")],
      },
    }
    assert_response :unprocessable_entity
  end

  test "a category image is cleaned the same way and exposed as image and image_url" do
    post api_v1_categories_url, headers: @staff_headers, params: {
      category: { name: "Summer #{SecureRandom.hex(2)}", image: generated_image_upload(2600, 1000, camera: "ProbeCam") },
    }
    assert_response :created

    category = Category.find(response.parsed_body.dig("data", "id"))
    assert_equal 2400, stored_image(category.image.blob).width
    body = response.parsed_body["data"]
    assert_equal body.dig("image", "url"), body["image_url"]
    assert_match(/ 1280w\z/, body.dig("image", "srcset", "webp"))
  end

  test "versions are served with a far-future public cache header" do
    product = products(:tshirt)
    product.images.attach(ImageUpload.normalize(generated_image_upload(400, 300)))
    url = ResponsiveImage.new(product.images.attachments.last, :product).as_json[:thumbnail_url]

    get URI(url).path
    follow_redirect! while response.redirect?

    assert_response :success
    assert_equal "image/webp", response.media_type
    cache = response.headers["Cache-Control"]
    assert_includes cache, "public"
    assert cache[/max-age=(\d+)/, 1].to_i >= 1.year.to_i, "expected a long max-age, got #{cache}"
  end

  # ------------------------------------------------------------------ logo and favicon

  test "the owner uploads a logo and favicon; the storefront serves them and the log records it" do
    put "/api/v1/admin/storefront/logo", headers: @owner_headers, params: { file: generated_image_upload(900, 300, format: :png, alpha: true, filename: "acme-logo.png") }
    assert_response :success
    assert_equal "acme-logo.png", response.parsed_body.dig("data", "branding", "logo", "filename")

    put "/api/v1/admin/storefront/favicon", headers: @owner_headers, params: { file: generated_image_upload(512, 512, format: :png) }
    assert_response :success

    get api_v1_storefront_config_url, as: :json
    config = response.parsed_body.dig("data", "storefront_config")
    assert_equal config.dig("logo", "url"), config["logo_url"]
    assert_match(/ 480w\z/, config.dig("logo", "srcset", "webp"))
    assert_match(%r{/rails/active_storage/representations/proxy/}, config["favicon_url"])
    assert config["apple_touch_icon_url"].present?

    changes = ActivityEvent.where(action: "settings.updated").order(:id).map(&:changes_made)
    assert_equal({ "storefront_config.logo" => { "from" => nil, "to" => "acme-logo.png" } }, changes.first)
  end

  test "replacing and removing the logo is logged with the file names" do
    put "/api/v1/admin/storefront/logo", headers: @owner_headers, params: { file: generated_image_upload(400, 200, filename: "old.jpg") }
    put "/api/v1/admin/storefront/logo", headers: @owner_headers, params: { file: generated_image_upload(400, 200, filename: "new.jpg") }
    delete "/api/v1/admin/storefront/logo", headers: @owner_headers
    assert_response :success
    assert_nil response.parsed_body.dig("data", "branding", "logo")

    logged = ActivityEvent.order(:id).map { |e| e.changes_made["storefront_config.logo"].values_at("from", "to") }
    assert_equal [[nil, "old.jpg"], %w[old.jpg new.jpg], ["new.jpg", nil]], logged
  end

  test "SVGs, tiny favicons and staff are refused" do
    svg = Tempfile.new(["logo", ".svg"])
    svg.write(%(<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>#{' ' * 64}))
    svg.rewind
    put "/api/v1/admin/storefront/logo", headers: @owner_headers,
                                          params: { file: Rack::Test::UploadedFile.new(svg.path, "image/svg+xml", true, original_filename: "logo.svg") }
    assert_response :unprocessable_entity

    put "/api/v1/admin/storefront/favicon", headers: @owner_headers, params: { file: generated_image_upload(16, 16, format: :png) }
    assert_response :unprocessable_entity
    assert_match "at least 48 pixels", response.parsed_body["error"]

    put "/api/v1/admin/storefront/logo", headers: @staff_headers, params: { file: generated_image_upload(400, 200) }
    assert_response :forbidden

    assert_not @store.reload.logo.attached?
    assert_not @store.favicon.attached?
  end

  test "logo and favicon URLs can no longer be typed into settings" do
    patch api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json,
                                              params: { storefront_config: { logo_url: "https://evil.example/logo.png", tagline: "Hi" } }
    assert_response :success
    assert_nil @store.reload.storefront_config["logo_url"]
  end
end
