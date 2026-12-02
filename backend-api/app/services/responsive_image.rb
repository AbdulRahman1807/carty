# frozen_string_literal: true

# Resized versions of an uploaded image for responsive delivery, and the JSON the storefront
# renders as <picture> (AVIF and WebP sources, a JPEG/PNG fallback, srcset by width).
#
#   ResponsiveImage.new(product.images.first, :product).as_json
#   # => { id:, url:, thumbnail_url:, width:, height:, srcset: { avif:, webp:, fallback: } }
#
# Versions are Active Storage variants: generated in the background right after upload
# (ImageVariantsJob, enqueued from config/initializers/responsive_images.rb) and otherwise on
# first request. URLs go through the storage proxy, which serves each version with a
# far-future Cache-Control header; a URL names the blob and the transformation, so it changes
# whenever the image does and can be cached forever.
class ResponsiveImage
  PROFILES = {
    # widths: generated in AVIF and WebP; fallback_widths: JPEG (PNG when the upload is a PNG or
    # GIF, to keep transparency) for browsers without either. thumbnail: the single small URL.
    product: { widths: [320, 640, 960, 1280, 1600], fallback_widths: [640, 1280], formats: %i[avif webp], thumbnail: 320 },
    category: { widths: [320, 640, 960, 1280], fallback_widths: [640], formats: %i[avif webp], thumbnail: 320 },
    # Full-width homepage banners: a wide image for tablets and desktops, a portrait one for phones.
    banner: { widths: [640, 960, 1280, 1920, 2400], fallback_widths: [1280, 1920], formats: %i[avif webp], thumbnail: 640 },
    banner_mobile: { widths: [360, 540, 720, 1080], fallback_widths: [720], formats: %i[avif webp], thumbnail: 360 },
    logo: { widths: [160, 320, 480], fallback_widths: [320], formats: %i[webp], thumbnail: 160 },
    # Square PNG icons (browser tab, home screen); the source is cropped to fill.
    favicon: { widths: [], fallback_widths: [32, 180, 512], formats: [], fallback_format: :png, square: true, thumbnail: 32 },
  }.freeze

  # Which attachments get responsive versions.
  ATTACHMENTS = {
    %w[Product images] => :product,
    %w[Category image] => :category,
    %w[Collection image] => :category,
    %w[Banner image] => :banner,
    %w[Banner mobile_image] => :banner_mobile,
    %w[Organization logo] => :logo,
    %w[Organization favicon] => :favicon,
  }.freeze

  QUALITY = { avif: 50, webp: 75, jpeg: 80 }.freeze

  # A version's fingerprint (variation digest) covers its exact transformation. A URL's variation
  # key decodes the format as a UTF-8 string, so it is written that way here too: otherwise a
  # version requested by URL wouldn't match the one ImageVariantsJob already made, and would be
  # made a second time. (:avif.to_s is US-ASCII, which fingerprints differently.)
  FORMAT_NAMES = { avif: "avif", webp: "webp", jpeg: "jpeg", png: "png" }.freeze

  def self.profile_for(attachment)
    ATTACHMENTS[[attachment.record_type, attachment.name]]
  end

  # Whether this libvips can actually write AVIF, checked once per process by encoding a tiny
  # image. Listing ".avif" isn't enough: libheif can be installed without an AV1 encoder (on
  # Ubuntu 24.04 and newer Debian it's the separate libheif-plugin-aomenc package), and then
  # every AVIF version would fail. Without AVIF the storefront still gets WebP and the fallback.
  def self.avif_supported?
    return @avif_supported if defined?(@avif_supported)

    @avif_supported = probe_avif
  end

  def self.probe_avif
    require "vips"
    Vips::Image.black(8, 8).heifsave_buffer(compression: "av1", Q: QUALITY[:avif]).bytesize.positive?
  rescue LoadError, StandardError => e
    Rails.logger.warn("[ResponsiveImage] AVIF is unavailable, serving WebP and fallbacks only: #{e.message}")
    false
  end
  private_class_method :probe_avif

  attr_reader :attachment, :profile

  def initialize(attachment, profile)
    @attachment = attachment
    @profile = PROFILES.fetch(profile)
  end

  delegate :blob, to: :attachment

  def as_json(*)
    return plain_json unless blob.variable?

    {
      id: attachment.id,
      url: version_url(fallback_widths.last || widths.last, fallback_format),
      thumbnail_url: version_url(profile[:thumbnail], thumbnail_format),
      width: source_width,
      height: source_height,
      srcset: modern_formats.index_with { |format| srcset(widths, format) }
                            .merge(fallback: srcset(fallback_widths, fallback_format)),
    }
  end

  # The URL of one version (favicons and logos use single sizes).
  def version_url(width, format)
    Rails.application.routes.url_helpers.rails_storage_proxy_url(variant(width, format))
  end

  # Every version this image is served in; ImageVariantsJob generates them all.
  def versions
    (modern_formats.flat_map { |format| widths.map { |w| [w, format] } } +
      fallback_widths.map { |w| [w, fallback_format] } +
      [[profile[:thumbnail], thumbnail_format]]).uniq
  end

  def variant(width, format)
    blob.variant(transformations(width, format))
  end

  private

  # A file Active Storage can't transform (shouldn't happen: uploads are checked to be JPEG,
  # PNG, GIF, WebP or AVIF) is served as it is.
  def plain_json
    url = Rails.application.routes.url_helpers.rails_storage_proxy_url(blob)
    { id: attachment.id, url: url, thumbnail_url: url, width: source_width, height: source_height, srcset: {} }
  end

  def srcset(list, format)
    list.map { |w| "#{version_url(w, format)} #{w}w" }.join(", ")
  end

  def transformations(width, format)
    resize = profile[:square] ? { resize_to_fill: [width, width] } : { resize_to_limit: [width, nil] }
    saver = { strip: true }
    saver[:quality] = QUALITY[format] if QUALITY.key?(format)
    saver[:interlace] = true if format == :jpeg
    resize.merge(format: FORMAT_NAMES.fetch(format), saver: saver)
  end

  def modern_formats
    profile[:formats].select { |format| format != :avif || self.class.avif_supported? }
  end

  def thumbnail_format
    profile[:formats].include?(:webp) ? :webp : fallback_format
  end

  def fallback_format
    return profile[:fallback_format] if profile[:fallback_format]

    blob.content_type.in?(%w[image/png image/gif]) ? :png : :jpeg
  end

  # Widths no larger than the image itself (never upscale), plus the image's own width when it
  # is smaller than the largest version, so each srcset entry describes the real file width.
  def widths
    fit(profile[:widths])
  end

  def fallback_widths
    fit(profile[:fallback_widths])
  end

  def fit(list)
    return list if profile[:square] || source_width.nil?

    smaller = list.select { |w| w < source_width }
    smaller << source_width if list.any? && list.max >= source_width
    smaller.uniq
  end

  def source_width
    blob.metadata["width"]&.to_i
  end

  def source_height
    blob.metadata["height"]&.to_i
  end
end
