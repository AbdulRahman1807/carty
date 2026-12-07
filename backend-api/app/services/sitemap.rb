# frozen_string_literal: true

require "builder"

# The store's sitemap (sitemaps.org protocol, with Google's image extension): the homepage,
# product listing, policy pages, the store's About and FAQ pages once written, and every active category, collection and product with when it
# last changed. Empty while the store is a draft, so nothing is indexed before launch.
class Sitemap
  # The protocol allows 50,000 URLs per file; a single store stays well below that. Past it, the
  # newest products are kept and the rest wait for a sitemap index.
  MAX_URLS = 50_000

  STATIC_PATHS = %w[/ /products /terms /privacy /refund-policy /shipping-policy /contact].freeze

  def initialize(store, base_url: Rails.configuration.client_url)
    @store = store
    @base = base_url.to_s.chomp("/")
  end

  def to_xml
    xml = Builder::XmlMarkup.new(indent: 1)
    xml.instruct! :xml, version: "1.0", encoding: "UTF-8"
    xml.urlset(xmlns: "http://www.sitemaps.org/schemas/sitemap/0.9",
               "xmlns:image": "http://www.google.com/schemas/sitemap-image/1.1") do
      entries.each do |entry|
        xml.url do
          xml.loc url(entry[:path])
          xml.lastmod entry[:lastmod].utc.iso8601 if entry[:lastmod]
          xml.tag!("image:image") { xml.tag!("image:loc", entry[:image]) } if entry[:image]
        end
      end
    end
  end

  # Changes whenever anything listed in the sitemap changes (for HTTP caching).
  def cache_key
    [
      @store.cache_key_with_version,
      @store.products.maximum(:updated_at),
      @store.categories.maximum(:updated_at),
      @store.collections.maximum(:updated_at),
      @store.store_pages.maximum(:updated_at),
    ]
  end

  private

  def entries
    return [] unless @store.published? && @store.is_active?

    list = STATIC_PATHS.map { |path| { path: path } }
    list += StorePage.published_for(@store.id).select { |_slug, written| written }.keys.map { |slug| { path: "/#{slug}" } }
    list += @store.categories.where(is_active: true).order(:id).map { |c| { path: "/categories/#{c.slug}", lastmod: c.updated_at } }
    list += @store.collections.active.order(:id).map { |c| { path: "/collections/#{c.slug}", lastmod: c.updated_at } }
    remaining = MAX_URLS - list.size
    products = @store.products.where(status: "active").order(updated_at: :desc).limit(remaining)
                     .with_attached_images.to_a
    list + products.map do |product|
      attachment = product.images.attachments.first
      {
        path: "/products/#{product.slug}",
        lastmod: product.updated_at,
        image: attachment && ResponsiveImage.new(attachment, :product).as_json[:url],
      }
    end
  end

  def url(path)
    "#{@base}#{path}"
  end
end
