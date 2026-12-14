# frozen_string_literal: true

# Checks an attached image with ImageSafetyValidator before the record is saved (products and
# categories). The model decides which attachments to check and where the error goes.
module SafeImageAttachments
  extend ActiveSupport::Concern

  private

  # Why the image can't be kept, or nil when it's fine. too_large is the model's own wording.
  # Only files being attached now are checked: a stored one was checked when it was attached, and
  # downloading every file again on each save would cost a storage read per image.
  def image_safety_error(img, too_large:)
    return unless checkable?(img)
    return too_large if img.blob.byte_size > ImageSafetyValidator::MAX_BYTES

    begin
      bytes = extract_image_bytes(img)
      return "contains an empty or unreadable file." if bytes.blank?

      result = ImageSafetyValidator.validate(
        bytes,
        filename: img.blob.filename.to_s,
        declared_type: img.blob.content_type.to_s,
        scan_markup: !image_reencoded?(img)
      )
      "failed file validation: #{result[:error]}" unless result[:valid]
    rescue StandardError => e
      Rails.logger.warn("#{self.class.name} image validation warning: #{e.message}")
      "could not be validated for safety."
    end
  end

  # A newly attached file, other than one ImageUpload stored earlier being attached again (which
  # is how the product form reorders photos).
  def checkable?(img)
    attachable = pending_attachable(img)
    attachable.present? && !(attachable.is_a?(ActiveStorage::Blob) && image_reencoded?(img))
  end

  # Re-encoded by ImageUpload (just now, or when it was first stored): its bytes came from
  # libvips, so the markup scan is skipped (see ImageUpload).
  def image_reencoded?(img)
    attachable = pending_attachable(img)
    return ImageUpload.reencoded?(attachable) if attachable.is_a?(Hash)

    img.blob.metadata[ImageUpload::REENCODED] == true
  end

  # The file a not-yet-saved attachment was built from: blobs line up with attachables one to
  # one (matching by filename would check the wrong file when two share a name).
  def pending_attachable(img)
    change = attachment_changes[img.name.to_s]
    return unless change.respond_to?(:blob) || change.respond_to?(:blobs)

    attachables = change.respond_to?(:attachables) ? change.attachables : [change.attachable]
    blobs = change.respond_to?(:blobs) ? change.blobs : [change.blob]
    index = blobs.index { |blob| blob.equal?(img.blob) }
    index && attachables[index]
  end

  def extract_image_bytes(img)
    matching = pending_attachable(img)
    if matching
      io = matching.is_a?(Hash) ? matching[:io] : matching
      if io.respond_to?(:read)
        io.rewind if io.respond_to?(:rewind)
        bytes = io.read(ImageSafetyValidator::MAX_BYTES + 1)
        io.rewind if io.respond_to?(:rewind)
        return bytes
      end
    end

    if img.blob.service.exist?(img.blob.key)
      img.blob.download
    end
  rescue StandardError
    nil
  end
end
