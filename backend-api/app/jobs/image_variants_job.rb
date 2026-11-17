# frozen_string_literal: true

# Generates every responsive version of a newly attached image (ResponsiveImage#versions) so
# the first shopper to see it doesn't wait for AVIF encoding. Enqueued for each new attachment
# that ResponsiveImage::ATTACHMENTS covers (config/initializers/responsive_images.rb).
# Re-running is cheap: versions that already exist are skipped by Active Storage.
class ImageVariantsJob < ApplicationJob
  queue_as :default

  # The image may be replaced or removed before the job runs; there is nothing to do then.
  discard_on ActiveJob::DeserializationError, ActiveRecord::RecordNotFound

  def perform(attachment)
    profile = ResponsiveImage.profile_for(attachment)
    return unless profile && attachment.blob&.variable?

    image = ResponsiveImage.new(attachment, profile)
    image.versions.each do |width, format|
      image.variant(width, format).processed
    end
  end
end
