require "test_helper"

class ResponsiveImageTest < ActiveSupport::TestCase
  include TestImages
  include ActiveJob::TestHelper

  setup do
    @product = products(:tshirt)
  end

  def attach(width, height, **options)
    @product.images.attach(ImageUpload.normalize(generated_image_upload(width, height, **options)))
    @product.images.attachments.last
  end

  def widths(srcset)
    srcset.split(", ").map { |entry| entry.split(" ").last.to_i }
  end

  test "a large photo gets AVIF and WebP at every width and a JPEG fallback" do
    json = ResponsiveImage.new(attach(2400, 1600), :product).as_json

    assert_equal [2400, 1600], json.values_at(:width, :height)
    assert_equal [320, 640, 960, 1280, 1600], widths(json[:srcset][:avif])
    assert_equal [320, 640, 960, 1280, 1600], widths(json[:srcset][:webp])
    assert_equal [640, 1280], widths(json[:srcset][:fallback])
    assert_includes json[:url], "/rails/active_storage/representations/proxy/", "served through the cacheable proxy"
    assert_not_equal json[:url], json[:thumbnail_url]
  end

  test "a small image is never upscaled: its own width ends each list" do
    json = ResponsiveImage.new(attach(700, 500), :product).as_json

    assert_equal [320, 640, 700], widths(json[:srcset][:webp])
    assert_equal [640, 700], widths(json[:srcset][:fallback])
  end

  test "a PNG falls back to PNG to keep transparency" do
    image = ResponsiveImage.new(attach(800, 800, format: :png, alpha: true), :product)
    assert_includes image.versions, [640, :png]
    assert_not(image.versions.any? { |_, format| format == :jpeg })
  end

  test "without AVIF support the storefront still gets WebP and the fallback" do
    ResponsiveImage.stub(:avif_supported?, false) do
      json = ResponsiveImage.new(attach(1000, 800), :product).as_json
      assert_equal %i[webp fallback], json[:srcset].keys
    end
  end

  test "attaching a product image queues its versions, and the job makes real AVIF, WebP and JPEG files" do
    assert_enqueued_with(job: ImageVariantsJob) { attach(700, 400) }
    attachment = @product.images.attachments.last

    perform_enqueued_jobs(only: ImageVariantsJob)

    image = ResponsiveImage.new(attachment, :product)
    assert_equal image.versions.size, ActiveStorage::VariantRecord.where(blob_id: attachment.blob_id).count
    { [640, :avif] => "image/avif", [700, :webp] => "image/webp", [640, :jpeg] => "image/jpeg" }.each do |(width, format), type|
      variant = image.variant(width, format)
      assert ActiveStorage::VariantRecord.exists?(blob_id: attachment.blob_id, variation_digest: variant.variation.digest),
             "#{width}w #{format} should already exist"
      file = vips_image(variant.image.download)
      assert_equal width, file.width
      assert_equal type, variant.image.content_type
    end
  end

  test "AVIF counts as supported only if libvips can really encode it" do
    assert ResponsiveImage.send(:probe_avif), "this environment should encode AVIF (CI installs libheif-plugin-aomenc)"

    # libheif without an AV1 encoder lists .avif but fails to write it.
    failing = Object.new
    def failing.heifsave_buffer(**) = raise(Vips::Error, "heifsave: Unsupported compression")
    Vips::Image.stub(:black, failing) do
      assert_not ResponsiveImage.send(:probe_avif)
    end
  end

  test "a version requested by URL is the one the job already made, not a second copy" do
    attachment = attach(700, 400)
    perform_enqueued_jobs(only: ImageVariantsJob)
    image = ResponsiveImage.new(attachment, :product)

    image.versions.each do |width, format|
      variant = image.variant(width, format)
      assert_equal variant.variation.digest, ActiveStorage::Variation.decode(variant.variation.key).digest,
                   "#{width}w #{format} changes when decoded from its URL"
    end
    assert_no_difference -> { ActiveStorage::VariantRecord.count } do
      image.versions.each { |width, format| attachment.blob.representation(image.variant(width, format).variation.key).processed }
    end
  end

  test "attachments that aren't storefront images queue nothing" do
    assert_no_enqueued_jobs(only: ImageVariantsJob) do
      ActiveStorage::Blob.create_and_upload!(io: StringIO.new("report"), filename: "report.txt").tap do |blob|
        ActiveStorage::Attachment.create!(name: "export", record: users(:admin), blob: blob)
      end
    end
  end

  test "favicons are square PNGs" do
    store = organizations(:default)
    store.favicon.attach(ImageUpload.normalize(generated_image_upload(600, 400)))
    perform_enqueued_jobs(only: ImageVariantsJob)

    icon = ResponsiveImage.new(store.favicon.attachment, :favicon)
    file = vips_image(icon.variant(180, :png).processed.image.download)
    assert_equal [180, 180], [file.width, file.height]
  end
end
