require "test_helper"

class ImageUploadTest < ActiveSupport::TestCase
  include TestImages

  test "a phone photo is turned upright, stripped of EXIF and capped at 2400 pixels" do
    upload = generated_image_upload(3000, 2000, orientation: 6, camera: "ProbeCam")
    assert_includes vips_image(File.binread(upload.path)).get_fields, "exif-ifd0-Make", "the source really carries EXIF"

    result = ImageUpload.normalize(upload)
    image = vips_image(result[:io].read)

    assert_equal [1600, 2400], [image.width, image.height], "rotated to portrait, longest side 2400"
    assert_empty image.get_fields.grep(/exif|xmp|iptc|orientation/), "no metadata may survive"
    assert_equal({ "width" => 1600, "height" => 2400, "analyzed" => true, "identified" => true, "reencoded" => true }, result[:metadata])
    assert_equal ["image/jpeg", "photo.jpg"], result.values_at(:content_type, :filename)
  end

  test "a small PNG keeps its size, format and transparency" do
    result = ImageUpload.normalize(generated_image_upload(400, 300, format: :png, alpha: true))
    image = vips_image(result[:io].read)

    assert_equal [400, 300, 4], [image.width, image.height, image.bands]
    assert_equal "image/png", result[:content_type]
  end

  test "an AVIF photo is accepted, stripped of EXIF, capped at 2400 pixels and kept as AVIF" do
    skip "libheif has no AV1 encoder here" unless ResponsiveImage.avif_supported?

    upload = generated_image_upload(3000, 1500, format: :avif, camera: "ProbeCam")
    assert ImageSafetyValidator.validate(File.binread(upload.path), filename: "photo.avif", declared_type: "image/avif")[:valid]

    result = ImageUpload.normalize(upload)
    image = vips_image(result[:io].read)

    assert_equal [2400, 1200], [image.width, image.height]
    assert_empty image.get_fields.grep(/exif|xmp|iptc/), "no metadata may survive"
    assert_equal ["image/avif", "photo.avif"], result.values_at(:content_type, :filename)
    assert_equal [2400, 1200], result[:metadata].values_at("width", "height")
  end

  test "an AVIF larger than the pixel limit is rejected from its header" do
    skip "libheif has no AV1 encoder here" unless ResponsiveImage.avif_supported?

    bytes = generated_image_bytes(64, 64, format: :avif)
    assert_equal [64, 64], ImageSafetyValidator.validate(bytes, filename: "a.avif").values_at(:width, :height)

    # Claim 9000x9000 in the size property: the file must be refused without being decoded.
    at = bytes.index("ispe".b)
    bytes[(at + 8)..(at + 15)] = [9000, 9000].pack("NN")
    result = ImageSafetyValidator.validate(bytes, filename: "a.avif", declared_type: "image/avif")
    assert_not result[:valid]
    assert_match(/exceed maximum allowed dimension/, result[:error])
  end

  test "a GIF is re-encoded from its pixels, so nothing appended to the file survives" do
    bytes = File.binread(generated_image_upload(120, 80, format: :gif).path)
    payload = "<img src=x onerror=alert(1)>".b
    upload = upload_of(bytes.sub(/;\z/n, payload + ";".b), "photo.gif", "image/gif")

    result = ImageUpload.normalize(upload)
    stored = result[:io].read

    assert_not_includes stored, payload
    assert_equal [120, 80], result[:metadata].values_at("width", "height")
    assert result[:metadata]["reencoded"]
  end

  test "an animated GIF keeps its frames" do
    frame = Vips::Image.black(16, 16, bands: 3)
    frames = Vips::Image.arrayjoin([frame.cast(:uchar), (frame + 200).cast(:uchar)], across: 1)
                        .copy(interpretation: :srgb).mutate { |m| m.set_type!(GObject::GINT_TYPE, "page-height", 16) }

    result = ImageUpload.normalize(upload_of(frames.gifsave_buffer, "spin.gif", "image/gif"))
    stored = Vips::Image.new_from_buffer(result[:io].read, "", n: -1)

    assert_equal 2, stored.get("n-pages")
    assert_equal [16, 16], result[:metadata].values_at("width", "height")
  end

  test "the format comes from the file's bytes, whatever case the browser declared" do
    bytes = File.binread(generated_image_upload(300, 200, camera: "ProbeCam").path)

    result = ImageUpload.normalize(upload_of(bytes, "photo.jpg", "IMAGE/JPEG"))

    assert_equal "image/jpeg", result[:content_type]
    assert result[:metadata]["reencoded"]
    assert_empty vips_image(result[:io].read).get_fields.grep(/exif/), "the camera details must not be stored"
  end

  test "a file that isn't a safe image is refused without being decoded" do
    upload = upload_of("<svg onload=alert(1)>#{'x' * 64}</svg>", "fake.jpg", "image/jpeg")

    Vips::Image.stub(:new_from_buffer, ->(*) { flunk "untrusted bytes must not be decoded" }) do
      assert_raises(ImageUpload::UnreadableImage) { ImageUpload.normalize(upload) }
    end
  end

  private

  def upload_of(bytes, filename, content_type)
    file = Tempfile.new(["upload", File.extname(filename)], binmode: true)
    file.write(bytes)
    file.rewind
    Rack::Test::UploadedFile.new(file.path, content_type, true, original_filename: filename)
  end
end
