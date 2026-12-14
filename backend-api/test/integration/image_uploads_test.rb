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

  test "a photo removed in a save that fails keeps its file; a save that succeeds deletes it" do
    product_with_images([generated_image_upload(800, 600), generated_image_upload(700, 500)])
    assert_response :created
    product = Product.find(response.parsed_body.dig("data", "id"))
    attachment = product.images.attachments.first
    blob = attachment.blob
    variant = product.variants.first

    patch api_v1_product_url(product), headers: @staff_headers, as: :json, params: {
      product: { delete_image_ids: [attachment.id], variants_attributes: [{ id: variant.id, price: "-5" }] },
    }
    assert_response :unprocessable_entity
    assert blob.reload.service.exist?(blob.key), "the file of a photo still attached is kept"
    assert_equal 2, product.reload.images.count

    perform_enqueued_jobs do
      patch api_v1_product_url(product), headers: @staff_headers, as: :json, params: { product: { delete_image_ids: [attachment.id] } }
    end
    assert_response :success
    assert_equal 1, product.reload.images.count
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key)
  end

  # ------------------------------------------------------------------ several files, hidden markup

  def product_with_images(images)
    post api_v1_products_url, headers: @staff_headers, params: {
      product: {
        name: "Multi #{SecureRandom.hex(2)}", category_id: @category.id, status: "active",
        variants_attributes: [{ name: "M", sku: "MUL-#{SecureRandom.hex(3)}", price: 10, stock: 1 }],
        images: images,
      },
    }
  end

  def upload_of(bytes, filename, content_type)
    file = Tempfile.new(["upload", File.extname(filename)])
    file.binmode
    file.write(bytes)
    file.rewind
    Rack::Test::UploadedFile.new(file.path, content_type, true, original_filename: filename)
  end

  # A PNG carrying SVG markup in an extra chunk right after its header, as AI-made images do in
  # their provenance (C2PA) data.
  def png_with_svg_chunk
    png = generated_image_bytes(600, 600, format: :png)
    data = %(<svg width="16" xmlns="http://www.w3.org/2000/svg"><path d="M0 0"/></svg>).b
    chunk = [data.bytesize].pack("N") + "caBX".b + data + [Zlib.crc32("caBX#{data}")].pack("N")
    ihdr_end = 8 + 4 + 4 + 13 + 4
    png.byteslice(0, ihdr_end) + chunk + png.byteslice(ihdr_end..)
  end

  test "several photos in one save are all stored, including two with the same file name" do
    product_with_images([generated_image_upload(400, 300, filename: "a.jpeg"), generated_image_upload(300, 400, format: :webp, filename: "a.webp")])
    assert_response :created
    id = response.parsed_body.dig("data", "id")

    put api_v1_product_url(id), headers: @staff_headers, params: {
      product: { images: [generated_image_upload(500, 500, filename: "b.jpeg"), generated_image_upload(200, 200, filename: "b.jpeg")] },
    }
    assert_response :success
    assert_equal 4, Product.find(id).images.count
  end

  test "a broken file is refused even when it shares its name with a good one" do
    product_with_images([generated_image_upload(400, 300, filename: "b.jpeg"), upload_of("\xFF\xD8\xFF".b + ("x" * 200), "b.jpeg", "image/jpeg")])
    assert_response :unprocessable_entity
  end

  test "markup hidden in a photo is accepted and gone once the photo is re-encoded" do
    product_with_images([upload_of(png_with_svg_chunk, "ai.png", "image/png")])
    assert_response :created
    stored = Product.find(response.parsed_body.dig("data", "id")).images.first.blob.download
    assert_not_includes stored, "<svg"

    put "/api/v1/admin/storefront/logo", headers: @owner_headers, params: { file: upload_of(png_with_svg_chunk, "logo.png", "image/png") }
    assert_response :success
    assert_not_includes @store.reload.logo.blob.download, "<svg"
  end

  test "a GIF with markup hidden in it is written again from its pixels" do
    gif = generated_image_bytes(40, 40, format: :gif)
    product_with_images([upload_of(gif.byteslice(0...-1) + "<script>alert(1)</script>".b + ";".b, "x.gif", "image/gif")])

    assert_response :created
    stored = Product.find(response.parsed_body.dig("data", "id")).images.first.blob.download
    assert_not_includes stored, "<script"
  end

  test "an image given as anything but an uploaded file is refused" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(generated_image_bytes(50, 50)), filename: "direct.jpg", content_type: "image/jpeg")
    product_with_images([blob.signed_id])
    assert_response :unprocessable_entity
    assert_equal "This image couldn't be read. Try saving it again as PNG or JPEG.", response.parsed_body["error"]
  end
end
