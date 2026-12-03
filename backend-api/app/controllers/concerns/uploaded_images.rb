# frozen_string_literal: true

# Checks and cleans an uploaded image (ImageSafetyValidator, then ImageUpload) for models that
# don't validate their own image bytes: banners, collections, the store logo and favicon.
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

    # The markup scan only for GIFs: everything else is re-encoded (see ImageUpload).
    check = ImageSafetyValidator.validate(file.read(ImageSafetyValidator::MAX_BYTES + 1), filename: file.original_filename,
                                                                                         declared_type: file.content_type,
                                                                                         scan_markup: file.content_type == "image/gif")
    file.rewind
    return [nil, check[:error]] unless check[:valid]

    upload = ImageUpload.normalize(file)
    return [nil, ImageUpload::UnreadableImage.new.message] unless upload.is_a?(Hash)

    shorter_side = upload[:metadata].values_at("width", "height").min.to_i
    if shorter_side < min_size
      return [nil, "The #{label} must be at least #{min_size} pixels on each side#{" (#{size_hint})" if size_hint}."]
    end

    [upload, nil]
  rescue ImageUpload::UnreadableImage => e
    [nil, e.message]
  end

  def render_image_error(message)
    render json: { success: false, error: message }, status: :unprocessable_content
  end
end
