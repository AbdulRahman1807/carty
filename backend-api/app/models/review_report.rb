# frozen_string_literal: true

# A signed-in shopper telling the team a published review breaks the review rules. Reports never
# hide a review: the team decides, and a decision (approve or reject) closes every open report.
class ReviewReport < ApplicationRecord
  REASONS = %w[spam_or_fake abusive off_topic personal_information other].freeze

  belongs_to :review
  belongs_to :user

  before_validation { self.note = HtmlSanitizerService.plain_text(note).squish.presence if note }

  validates :reason, inclusion: { in: REASONS }
  validates :note, length: { maximum: 500 }, allow_nil: true
  validates :user_id, uniqueness: { scope: :review_id }

  scope :open, -> { where(resolved_at: nil) }

  def open?
    resolved_at.nil?
  end
end
