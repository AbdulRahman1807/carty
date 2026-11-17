# frozen_string_literal: true

require "image_processing/vips"

# Cleans an uploaded image before it is stored: turns it upright (EXIF orientation), removes
# all metadata (EXIF, GPS location, camera details) and scales it down to at most
# MAX_DIMENSION pixels on its longest side. Returns an attachable hash for Active Storage with
# the final width and height, so responsive versions can be listed straight away.
#
#   product.images.attach(ImageUpload.normalize(params[:file]))
#
# A file that fails ImageSafetyValidator is returned untouched so the model's own validation
# reports the problem; nothing untrusted is decoded. GIFs are kept as they are (re-encoding
# would drop their animation; GIF carries no EXIF).
class ImageUpload
  MAX_DIMENSION = 2400

  FORMATS = {
    "image/jpeg" => { format: "jpg", saver: { quality: 90, strip: true, interlace: true } },
    "image/png" => { format: "png", saver: { compression: 9, strip: true } },
    "image/webp" => { format: "webp", saver: { quality: 90, strip: true } },
  }.freeze

  def self.normalize(upload)
    new(upload).normalize
  end

  def initialize(upload)
    @upload = upload
  end

  def normalize
    return @upload unless @upload.respond_to?(:read) && @upload.respond_to?(:original_filename)

    bytes = read_upload
    content_type = @upload.content_type.to_s
    return @upload unless ImageSafetyValidator.validate(bytes, filename: @upload.original_filename, declared_type: content_type)[:valid]

    if content_type == "image/gif"
      image = Vips::Image.new_from_buffer(bytes, "")
      return attachable(StringIO.new(bytes), content_type, image.width, image.height, @upload.original_filename)
    end

    settings = FORMATS[content_type]
    return @upload unless settings

    # autorot turns the pixels upright and drops the orientation tag; strip drops the rest.
    processed = ImageProcessing::Vips.source(Vips::Image.new_from_buffer(bytes, "").autorot)
                                     .resize_to_limit(MAX_DIMENSION, MAX_DIMENSION)
                                     .convert(settings[:format])
                                     .saver(**settings[:saver])
                                     .call
    image = Vips::Image.new_from_file(processed.path)
    attachable(processed, content_type, image.width, image.height, @upload.original_filename)
  rescue Vips::Error => e
    # Undecodable despite looking valid: store the original and let validation decide.
    Rails.logger.warn("[ImageUpload] could not process #{@upload.original_filename}: #{e.message}")
    rewind_upload
    @upload
  end

  private

  def read_upload
    rewind_upload
    bytes = @upload.read(ImageSafetyValidator::MAX_BYTES + 1).to_s
    rewind_upload
    bytes
  end

  def rewind_upload
    @upload.rewind if @upload.respond_to?(:rewind)
  end

  def attachable(io, content_type, width, height, filename)
    {
      io: io,
      filename: filename,
      content_type: content_type,
      # Recorded here so the storefront knows the size at once (no separate analysis needed).
      metadata: { "width" => width, "height" => height, "analyzed" => true, "identified" => true },
    }
  end
end
