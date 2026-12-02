# app/models/review.rb
# frozen_string_literal: true

class Review < ApplicationRecord
  STATUSES = %w[pending approved rejected].freeze
  # Why a review can be rejected: only for breaking the review rules, never for being negative.
  REJECTION_REASONS = %w[spam_or_fake abusive off_topic personal_information other].freeze

  include AASM
  include StatusLifecycle

  # Moderation (AASM on status; change it through these events, see StatusLifecycle). A review
  # waits for the team, who approve or reject it and can change their mind; a customer editing
  # their review sends it back for moderation.
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :pending, initial: true
    state :approved, :rejected

    event :approve do
      transitions from: %i[pending approved rejected], to: :approved
    end

    event :reject do
      transitions from: %i[pending approved rejected], to: :rejected
    end

    event :resubmit do
      transitions from: %i[pending approved rejected], to: :pending
    end
  end

  MODERATION_EVENTS = { "approved" => :approve, "rejected" => :reject, "pending" => :resubmit }.freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: :reviews
  belongs_to :product
  belongs_to :user
  belongs_to :moderated_by, class_name: "User", optional: true

  before_validation :assign_org_id, on: :create
  before_validation :sanitize_content
  # A reason belongs to a rejection: approving, reopening or the customer's edit clears it.
  before_validation { self.rejection_reason = nil unless rejected? }

  validates :rating, presence: true,
                     numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 5 }
  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :body, presence: true, length: { maximum: 5000 }
  validates :title, length: { maximum: 255 }, allow_blank: true
  validates :user_id, uniqueness: { scope: :product_id, message: "has already reviewed this product" }
  validates :rejection_reason, inclusion: { in: REJECTION_REASONS }, if: :rejected?

  scope :approved, -> { where(status: "approved") }
  scope :pending, -> { where(status: "pending") }
  scope :rejected, -> { where(status: "rejected") }
  scope :recent, -> { order(created_at: :desc) }

  after_commit :recalculate_product_rating, on: [:create, :update, :destroy]

  # The team's decision. A rejection needs one of REJECTION_REASONS; approving or reopening
  # clears it. The review's text is never changed by the team.
  def moderate!(new_status, admin, note = nil, reason: nil)
    unless STATUSES.include?(new_status.to_s)
      errors.add(:status, "is not a valid moderation status")
      return false
    end

    assign_attributes(moderated_at: Time.current, moderated_by: admin, moderation_note: note.presence,
                      rejection_reason: (reason.presence if new_status.to_s == "rejected"))
    aasm.fire(MODERATION_EVENTS.fetch(new_status.to_s)) # sets the status; saved below
    save
  end

  private

  def assign_org_id
    self.org_id ||= product&.org_id
  end

  def sanitize_content
    self.title = HtmlSanitizerService.strip_tags(title) if title.present?
    self.body = HtmlSanitizerService.strip_tags(body) if body.present?
  end

  def recalculate_product_rating
    target_product = product || Product.find_by(id: product_id)
    target_product&.recalculate_rating_aggregates!
  end
end
