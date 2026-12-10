# frozen_string_literal: true

require "vips"

# Real image files for upload tests, generated with libvips so no binary fixtures are needed.
module TestImages
  # A solid-colour image of the given size and format (:jpeg, :png, :webp, :gif, :avif).
  # orientation: an EXIF orientation tag (6 = "rotate 90° clockwise to display").
  # camera: an EXIF camera make, to check metadata is stripped.
  def generated_image_bytes(width, height, format: :jpeg, orientation: nil, camera: nil, alpha: false)
    image = Vips::Image.black(width, height).add([180, 40, 40]).cast(:uchar)
    image = image.bandjoin(255) if alpha
    # Tagged sRGB like a decoded photo; libvips 8.16 won't save an untagged (multiband) image as AVIF.
    image = image.copy(interpretation: :srgb)
    image.set_type(GObject::GINT_TYPE, "orientation", orientation) if orientation
    image.set_type(GObject::GSTR_TYPE, "exif-ifd0-Make", camera) if camera
    case format
    when :jpeg then image.jpegsave_buffer(Q: 85)
    when :png then image.pngsave_buffer
    when :webp then image.webpsave_buffer
    when :gif then image.gifsave_buffer
    when :avif then image.heifsave_buffer(compression: "av1", Q: 60)
    end
  end

  def generated_image_upload(width, height, format: :jpeg, filename: nil, **options)
    extension = { jpeg: "jpg", png: "png", webp: "webp", gif: "gif", avif: "avif" }.fetch(format)
    file = Tempfile.new(["upload", ".#{extension}"])
    file.binmode
    file.write(generated_image_bytes(width, height, format: format, **options))
    file.rewind
    content_type = { jpeg: "image/jpeg", png: "image/png", webp: "image/webp", gif: "image/gif", avif: "image/avif" }.fetch(format)
    Rack::Test::UploadedFile.new(file.path, content_type, true, original_filename: filename || "photo.#{extension}")
  end

  def vips_image(bytes)
    Vips::Image.new_from_buffer(bytes, "")
  end
end
