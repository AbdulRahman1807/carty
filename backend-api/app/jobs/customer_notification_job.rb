# frozen_string_literal: true

# Deprecated name for NotificationJob, kept so jobs already enqueued under this class name (and
# not yet run when a release is deployed) still deliver. New code uses Notifications.deliver_later.
class CustomerNotificationJob < NotificationJob
end
