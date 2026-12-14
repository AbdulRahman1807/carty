# frozen_string_literal: true

require "image_processing/vips"

# Cleans an uploaded image before it is stored: turns it upright (EXIF orientation), removes
# all metadata (EXIF, GPS location, camera details) and scales it down to at most
# MAX_DIMENSION pixels on its longest side. Returns an attachable hash for Active Storage with
# the final width and height, so responsive versions can be listed straight away.
#
#   product.images.attach(ImageUpload.normalize(params[:file]))
#
# Nothing is ever stored as uploaded. Every accepted file, animated GIFs included, is written
# again from its decoded pixels, which is what keeps hidden content (scripts, SVG markup) out of
# stored images. The format is the one the file's own bytes show (ImageSafetyValidator), never
# the one the browser claimed. A file that isn't a safe image, or that libvips can't decode,
# raises UnreadableImage (422).
class ImageUpload
  MAX_DIMENSION = 2400

  # Set in the metadata of every re-encoded image, so model validation knows its bytes are ours.
  REENCODED = "reencoded"

  class UnreadableImage < StandardError
    def initialize(message = "This image couldn't be read. Try saving it again as PNG or JPEG.")
      super
    end
  end

  GIF = "image/gif"

  FORMATS = {
    "image/jpeg" => { format: "jpg", saver: { quality: 90, strip: true, interlace: true } },
    "image/png" => { format: "png", saver: { compression: 9, strip: true } },
    "image/webp" => { format: "webp", saver: { quality: 90, strip: true } },
    "image/avif" => { format: "avif", saver: { quality: 80, strip: true } },
  }.freeze

  def self.normalize(upload)
    new(upload).normalize
  end

  def initialize(upload)
    @upload = upload
  end

  def normalize
    raise UnreadableImage unless @upload.respond_to?(:read) && @upload.respond_to?(:original_filename)

    bytes = read_upload
    # No markup scan: the bytes are never stored, only the pixels decoded from them.
    check = ImageSafetyValidator.validate(bytes, filename: @upload.original_filename,
                                                 declared_type: @upload.content_type.to_s, scan_markup: false)
    raise UnreadableImage, check[:error] unless check[:valid]

    content_type = check[:mime_type]
    content_type == GIF ? reencode_animation(bytes) : reencode_still(bytes, content_type)
  rescue Vips::Error => e
    Rails.logger.warn("[ImageUpload] could not process #{@upload.original_filename}: #{e.message}")
    raise UnreadableImage
  end

  # True for an attachable this class re-encoded (see REENCODED).
  def self.reencoded?(attachable)
    attachable.is_a?(Hash) && attachable.dig(:metadata, REENCODED) == true
  end

  private

  def reencode_still(bytes, content_type)
    settings = FORMATS.fetch(content_type)
    # autorot turns the pixels upright and drops the orientation tag; strip drops the rest.
    processed = ImageProcessing::Vips.source(Vips::Image.new_from_buffer(bytes, "").autorot)
                                     .resize_to_limit(MAX_DIMENSION, MAX_DIMENSION)
                                     .convert(settings[:format])
                                     .saver(**settings[:saver])
                                     .call
    image = Vips::Image.new_from_file(processed.path)
    attachable(processed, content_type, image.width, image.height)
  end

  # Every frame is loaded (n: -1), so the animation survives. libvips reads only the header until
  # pixels are needed, so an animation that would decode to too many is refused before it is.
  def reencode_animation(bytes)
    image = Vips::Image.new_from_buffer(bytes, "", n: -1)
    if image.width * image.height > ImageSafetyValidator::MAX_PIXELS
      raise UnreadableImage, "This animation is too large. Use fewer frames or a smaller size."
    end

    frame_height = image.get_fields.include?("page-height") ? image.get("page-height") : image.height
    attachable(StringIO.new(image.gifsave_buffer(strip: true)), GIF, image.width, frame_height)
  end

  def read_upload
    rewind_upload
    bytes = @upload.read(ImageSafetyValidator::MAX_BYTES + 1).to_s
    rewind_upload
    bytes
  end

  def rewind_upload
    @upload.rewind if @upload.respond_to?(:rewind)
  end

  def attachable(io, content_type, width, height)
    # The size is recorded here so the storefront knows it at once (no separate analysis needed).
    metadata = { "width" => width, "height" => height, "analyzed" => true, "identified" => true, REENCODED => true }
    { io: io, filename: @upload.original_filename, content_type: content_type, metadata: metadata }
  end
end
