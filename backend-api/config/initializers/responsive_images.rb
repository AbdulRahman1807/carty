# frozen_string_literal: true

# Generate responsive versions (ResponsiveImage) in the background as soon as an image is
# attached to a product, a category or the store's logo/favicon.
Rails.application.config.after_initialize do
  ActiveSupport.on_load(:active_storage_attachment) do
    after_create_commit do
      ImageVariantsJob.perform_later(self) if ResponsiveImage.profile_for(self)
    end
  end
end
