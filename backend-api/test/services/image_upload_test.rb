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

  test "a GIF is stored as it is, with its size recorded" do
    upload = generated_image_upload(120, 80, format: :gif)
    result = ImageUpload.normalize(upload)

    assert_equal File.binread(upload.path), result[:io].read
    assert_equal [120, 80], result[:metadata].values_at("width", "height")
  end

  test "a file that isn't a safe image is passed through for the model to reject, without being decoded" do
    file = Tempfile.new(["fake", ".jpg"])
    file.write("<svg onload=alert(1)>#{'x' * 64}</svg>")
    file.rewind
    upload = Rack::Test::UploadedFile.new(file.path, "image/jpeg", true, original_filename: "fake.jpg")

    Vips::Image.stub(:new_from_buffer, ->(*) { flunk "untrusted bytes must not be decoded" }) do
      assert_same upload, ImageUpload.normalize(upload)
    end
  end
end
