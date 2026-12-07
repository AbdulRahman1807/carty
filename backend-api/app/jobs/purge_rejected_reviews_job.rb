# frozen_string_literal: true

# Deletes reviews the team removed (rejected) once Review::REJECTED_RETENTION has passed since the
# decision. The text of a review that broke the rules isn't kept longer than that. Runs daily.
class PurgeRejectedReviewsJob < ApplicationJob
  queue_as :default

  def perform
    Review.past_retention.find_each(&:destroy)
  end
end
