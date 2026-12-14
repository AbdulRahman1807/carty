# frozen_string_literal: true

# Cleans an uploaded image (ImageUpload, which checks it first) for the images that are attached
# outside a product or category form: banners, collections, the store logo and favicon.
#
#   attachable, error = prepare_image_upload(params[:image])
#   return render_image_error(error) if error
module UploadedImages
  extend ActiveSupport::Concern

  private

  # [attachable, nil] for a usable image, [nil, message] otherwise. label names the image in
  # messages ("logo"); size_hint follows the minimum size ("512 × 512 works best").
  def prepare_image_upload(file, min_size: 1, label: "image", size_hint: nil)
    return [nil, "Choose an image to upload."] unless file.respond_to?(:read) && file.respond_to?(:original_filename)

    upload = ImageUpload.normalize(file)
    shorter_side = upload[:metadata].values_at("width", "height").min.to_i
    if shorter_side < min_size
      return [nil, "The #{label} must be at least #{min_size} pixels on each side#{" (#{size_hint})" if size_hint}."]
    end

    [upload, nil]
  rescue ImageUpload::UnreadableImage => e
    [nil, e.message]
  end

  def render_image_error(message)
    render_error("common.validation_error", message, :unprocessable_content)
  end
end
