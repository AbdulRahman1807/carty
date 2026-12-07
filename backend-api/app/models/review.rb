# app/models/review.rb
# frozen_string_literal: true

class Review < ApplicationRecord
  STATUSES = %w[pending approved rejected].freeze
  # Why a review can be rejected: only for breaking the review rules, never for being negative.
  REJECTION_REASONS = %w[spam_or_fake abusive off_topic personal_information author_requested_removal other].freeze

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

  before_validation :assign_org_id, on: :create
  before_validation :sanitize_content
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
  validates :rejection_reason, inclusion: { in: REJECTION_REASONS }, if: :rejected?

  scope :approved, -> { where(status: "approved") }
  scope :pending, -> { where(status: "pending") }
  scope :rejected, -> { where(status: "rejected") }
  scope :recent, -> { order(created_at: :desc) }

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
    self.title = HtmlSanitizerService.strip_tags(title) if title.present?
    self.body = HtmlSanitizerService.strip_tags(body) if body.present?
  end

  def recalculate_product_rating
    target_product = product || Product.find_by(id: product_id)
    # Gone when the review was removed along with its product: nothing left to update
    return if target_product.nil? || target_product.destroyed?

    target_product.recalculate_rating_aggregates!
  end
end
