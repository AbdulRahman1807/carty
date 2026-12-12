# app/models/review.rb
# frozen_string_literal: true

class Review < ApplicationRecord
  STATUSES = %w[pending approved rejected].freeze
  # Why a review can be rejected: only for breaking the review rules, never for being negative.
  REJECTION_REASONS = %w[spam_or_fake abusive off_topic personal_information author_requested_removal other].freeze

  # A removed (rejected) review is kept this long for the author's appeal, then deleted.
  REJECTED_RETENTION = 180.days
  REPLY_MAX_LENGTH = 1000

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
  # A guest checkout has no account, so its review belongs to the order it came from (and has no
  # user); an account's review has both. Every new review records its order.
  belongs_to :user, optional: true
  belongs_to :order, optional: true
  belongs_to :moderated_by, class_name: "User", optional: true
  belongs_to :replied_by, class_name: "User", optional: true
  has_many :reports, class_name: "ReviewReport", dependent: :delete_all, inverse_of: :review

  before_validation :assign_org_id, on: :create
  before_validation :sanitize_content
  before_validation { self.reply_body = HtmlSanitizerService.plain_text(reply_body).strip.presence if reply_body }
  # A reason belongs to a rejection: approving, reopening or the customer's edit clears it.
  before_validation { self.rejection_reason = nil unless rejected? }

  validates :rating, presence: true,
                     numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 5 }
  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :body, presence: true, length: { maximum: 5000 }
  validates :title, length: { maximum: 255 }, allow_blank: true
  validates :user_id, uniqueness: { scope: :product_id, allow_nil: true, message: "has already reviewed this product" }
  validates :order_id, uniqueness: { scope: :product_id, allow_nil: true, message: "has already been used to review this product" }
  validate :belongs_to_a_user_or_an_order
  validates :reply_body, length: { maximum: REPLY_MAX_LENGTH }, allow_nil: true
  validates :rejection_reason, inclusion: { in: REJECTION_REASONS }, if: :rejected?

  scope :approved, -> { where(status: "approved") }
  scope :pending, -> { where(status: "pending") }
  scope :rejected, -> { where(status: "rejected") }
  scope :reported, -> { where(id: ReviewReport.open.select(:review_id)) }
  scope :past_retention, -> { rejected.where(moderated_at: ...REJECTED_RETENTION.ago) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }
  scope :highest_rated, -> { order(rating: :desc, created_at: :desc, id: :desc) }
  scope :lowest_rated, -> { order(rating: :asc, created_at: :desc, id: :desc) }

  after_commit :recalculate_product_rating, on: [:create, :update, :destroy]

  # The team's decision. A rejection needs one of REJECTION_REASONS; approving or reopening
  # clears it. The review's text is never changed by the team.
  # Who wrote it: the account's name, or for a guest the name on the order.
  def author_name
    user&.name.presence || order&.customer_name
  end

  def author_email
    user&.email_address || order&.customer_email
  end

  # The author's edit: the review goes back for moderation, and says it was edited once published.
  def revise(attributes)
    assign_attributes(attributes)
    self.edited_at = Time.current if rating_changed? || title_changed? || body_changed?
    resubmit
  end

  def moderate!(new_status, admin, note = nil, reason: nil)
    unless STATUSES.include?(new_status.to_s)
      errors.add(:status, "is not a valid moderation status")
      return false
    end

    assign_attributes(moderated_at: Time.current, moderated_by: admin, moderation_note: note.presence,
                      rejection_reason: (reason.presence if new_status.to_s == "rejected"))
    aasm.fire(MODERATION_EVENTS.fetch(new_status.to_s)) # sets the status; saved below
    transaction do
      next false unless save

      # The decision answers whatever shoppers reported about it.
      ReviewReport.open.where(review_id: id).update_all(resolved_at: Time.current) # rubocop:disable Rails/SkipsModelValidations -- closing every open report in one statement
      true
    end
  end

  # The store's public answer; a blank one removes it. Returns false (with errors) if it's too long.
  def reply!(text, user)
    if text.to_s.strip.blank?
      assign_attributes(reply_body: nil, replied_at: nil, replied_by: nil)
    else
      assign_attributes(reply_body: text, replied_at: Time.current, replied_by: user)
    end
    save
  end

  private

  def belongs_to_a_user_or_an_order
    errors.add(:base, "A review needs an author: a customer account or an order") if user_id.blank? && order_id.blank?
  end

  def assign_org_id
    self.org_id ||= product&.org_id
  end

  def sanitize_content
    self.title = HtmlSanitizerService.plain_text(title).squish if title.present?
    self.body = HtmlSanitizerService.plain_text(body) if body.present?
  end

  def recalculate_product_rating
    target_product = product || Product.find_by(id: product_id)
    # Gone when the review was removed along with its product: nothing left to update
    return if target_product.nil? || target_product.destroyed?

    target_product.recalculate_rating_aggregates!
  end
end
