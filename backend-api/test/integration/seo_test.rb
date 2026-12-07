require "test_helper"

# Search engine support: products by slug, category pages by slug, /sitemap.xml and /robots.txt.
class SeoTest < ActionDispatch::IntegrationTest
  include TestImages

  setup do
    @store = organizations(:default)
    @tee = products(:tshirt)
    @clothing = categories(:clothing)
  end

  def json_data
    response.parsed_body["data"]
  end

  # Paginated lists come as { data: [...], meta: {...} } inside the envelope.
  def list_data
    json_data["data"]
  end

  def create_product(name, category)
    item = Product.new(name: name, organization: @store, status: "active", category: category)
    item.variants.build(name: "Standard", sku: "SKU-#{SecureRandom.hex(4)}", price: 10, stock: 5)
    item.tap(&:save!)
  end

  # ------------------------------------------------------------------ products and categories by slug

  test "a product is shown by its slug, its id, or a slug it used to have" do
    get api_v1_product_url("classic-tee"), as: :json
    assert_response :success
    assert_equal [@tee.id, "classic-tee"], [json_data["id"], json_data["slug"]]

    get api_v1_product_url(@tee.id), as: :json
    assert_equal "classic-tee", json_data["slug"]

    shirt = create_product("Linen Shirt", @clothing)
    shirt.update!(slug: "summer-linen-shirt")
    get api_v1_product_url("linen-shirt"), as: :json
    assert_response :success
    assert_equal "summer-linen-shirt", json_data["slug"], "the storefront redirects old addresses to this one"
  end

  test "an unknown slug or a product that isn't on sale is not found" do
    get api_v1_product_url("no-such-product"), as: :json
    assert_response :not_found

    @tee.update!(status: "draft")
    get api_v1_product_url("classic-tee"), as: :json
    assert_response :not_found
  end

  test "product and category payloads carry their slugs" do
    get api_v1_products_url, as: :json
    assert_equal "classic-tee", list_data.find { |p| p["id"] == @tee.id }["slug"]

    get api_v1_categories_url, as: :json
    assert_equal "clothing", list_data.find { |c| c["id"] == @clothing.id }["slug"]
  end

  test "the product list filters by category slug, including subcategories" do
    tops = Category.create!(name: "Tops", organization: @store, parent: @clothing)
    top = create_product("Crop Top", tops)
    other = create_product("Mug", Category.create!(name: "Kitchen", organization: @store))

    get api_v1_products_url, params: { category_slugs: "clothing" }
    ids = list_data.pluck("id")
    assert_includes ids, @tee.id
    assert_includes ids, top.id
    assert_not_includes ids, other.id

    get api_v1_products_url, params: { category_slugs: "clothing,kitchen" }
    assert_includes list_data.pluck("id"), other.id

    get api_v1_products_url, params: { category_slugs: "no-such-category" }
    assert_empty list_data, "an unknown category shows nothing rather than everything"
  end

  test "the storefront config tells the server-side renderer the site's public address" do
    get api_v1_storefront_config_url, as: :json
    assert_equal "http://storefront.test", json_data.dig("storefront_config", "site_url")
  end

  # ------------------------------------------------------------------ sitemap

  test "the sitemap lists the pages, categories, collections and products with their images" do
    @tee.images.attach(ImageUpload.normalize(generated_image_upload(800, 800)))
    Collection.create!(name: "Monsoon", organization: @store)
    Category.create!(name: "Hidden", organization: @store, is_active: false)

    get "/sitemap.xml"
    assert_response :success
    assert_equal "application/xml", response.media_type
    assert_equal "max-age=3600, public", response.headers["Cache-Control"]

    doc = Nokogiri::XML(response.body)
    ns = { "s" => "http://www.sitemaps.org/schemas/sitemap/0.9", "image" => "http://www.google.com/schemas/sitemap-image/1.1" }
    locs = doc.xpath("//s:url/s:loc", ns).map(&:text)
    %w[/ /products /terms /privacy /categories/clothing /collections/monsoon /products/classic-tee].each do |path|
      assert_includes locs, "http://storefront.test#{path}"
    end
    assert_not_includes locs, "http://storefront.test/categories/hidden"

    product = doc.xpath("//s:url[s:loc='http://storefront.test/products/classic-tee']", ns).first
    assert_match(/\A\d{4}-\d\d-\d\dT/, product.at_xpath("s:lastmod", ns).text)
    assert_match(%r{\Ahttps?://.+/rails/active_storage/}, product.at_xpath("image:image/image:loc", ns).text)
  end

  test "the sitemap lists the About and FAQ pages only once they have content" do
    get "/sitemap.xml"
    assert_not_includes response.body, "/about"
    assert_not_includes response.body, "/faq"

    StorePage.create!(organization: @store, slug: "about", body: "We make shirts.")
    get "/sitemap.xml"
    assert_includes response.body, "http://storefront.test/about"
    assert_not_includes response.body, "/faq"
  end

  test "the sitemap leaves out products that aren't on sale" do
    @tee.update!(status: "draft")

    get "/sitemap.xml"
    assert_not_includes response.body, "/products/classic-tee"
  end

  test "an unchanged sitemap answers 304 Not Modified, and a catalogue change refreshes it" do
    get "/sitemap.xml"
    etag = response.headers["ETag"]
    assert etag.present?

    get "/sitemap.xml", headers: { "If-None-Match" => etag }
    assert_response :not_modified

    travel 1.second do
      @tee.update!(name: "Classic Cotton Tee")
    end
    get "/sitemap.xml", headers: { "If-None-Match" => etag }
    assert_response :success
  end

  test "a draft store's sitemap is empty" do
    @store.update!(status: "draft")

    get "/sitemap.xml"
    assert_response :success
    assert_empty Nokogiri::XML(response.body).xpath("//xmlns:url")
  end

  # ------------------------------------------------------------------ robots.txt

  test "robots.txt keeps crawlers out of private pages and points to the sitemap" do
    get "/robots.txt"
    assert_response :success
    assert_equal "text/plain", response.media_type

    lines = response.body.lines(chomp: true)
    assert_equal "User-agent: *", lines.first
    %w[/admin /api/ /cart /checkout /profile /login].each { |path| assert_includes lines, "Disallow: #{path}" }
    assert_includes lines, "Disallow: /*?*search="
    assert_includes lines, "Sitemap: http://storefront.test/sitemap.xml"
    assert_not_includes lines, "Disallow: /"
  end

  test "robots.txt asks crawlers to stay out of a draft store" do
    @store.update!(status: "draft")

    get "/robots.txt"
    assert_equal "User-agent: *\nDisallow: /\n", response.body
  end
end
