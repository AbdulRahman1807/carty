# app/models/coupon.rb
# frozen_string_literal: true

class Coupon < ApplicationRecord
  DISCOUNT_TYPES = %w[percentage fixed_amount].freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: :coupons
  belongs_to :category, optional: true
  has_many :coupon_redemptions, dependent: :destroy
  has_many :orders, dependent: :nullify

  normalizes :code, with: ->(c) { c.to_s.strip.upcase }

  before_validation :normalize_attributes

  validates :code, presence: true, uniqueness: { scope: :org_id, case_sensitive: false }
  # Shoppers type it at checkout: letters, numbers, hyphens and underscores.
  validates :code, format: { with: /\A[A-Z0-9_-]{1,40}\z/, message: "can only have letters, numbers, hyphens and underscores (up to 40)" },
                   allow_blank: true
  validates :discount_type, presence: true, inclusion: { in: DISCOUNT_TYPES }
  validates :discount_value, presence: true, numericality: { greater_than: 0 }
  validates :min_subtotal, numericality: { greater_than_or_equal_to: 0 }
  validates :max_discount, numericality: { greater_than: 0 }, allow_nil: true
  validates :max_redemptions, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  # Required: every code is limited per customer, so using one needs a signed-in customer.
  validates :max_redemptions_per_user, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validate :validate_percentage_range
  validate :validate_time_window
  validate :category_belongs_to_same_organization

  scope :active, -> { where(is_active: true) }

  def percentage?
    discount_type == "percentage"
  end

  def fixed_amount?
    discount_type == "fixed_amount"
  end

  def active_in_time_window?(time = Time.current)
    return false unless is_active
    return false if starts_at.present? && time < starts_at
    return false if expires_at.present? && time > expires_at

    true
  end

  def active_redemptions
    coupon_redemptions.where(status: %w[reserved confirmed])
  end

  delegate :count, to: :active_redemptions, prefix: true

  def user_redemptions_count(user)
    return 0 unless user.present? && user.id.present?

    coupon_redemptions.where(user_id: user.id, status: %w[reserved confirmed]).count
  end

  def global_limit_reached?
    max_redemptions.present? && active_redemptions_count >= max_redemptions
  end

  def user_limit_reached?(user)
    return false if max_redemptions_per_user.blank?
    return true if user.nil? # Guest users cannot redeem user-limited coupons

    user_redemptions_count(user) >= max_redemptions_per_user
  end

  private

  def normalize_attributes
    self.code = code.to_s.strip.upcase if code.present?
    self.discount_type = discount_type.to_s.downcase if discount_type.present?
    self.min_subtotal ||= BigDecimal("0.00")
  end

  def validate_percentage_range
    if percentage? && discount_value.present? && discount_value > 100
      errors.add(:discount_value, "percentage discount cannot exceed 100%")
    end
  end

  def category_belongs_to_same_organization
    return unless category && org_id

    errors.add(:category, "must belong to this store") unless category.org_id == org_id
  end

  def validate_time_window
    if starts_at.present? && expires_at.present? && starts_at > expires_at
      errors.add(:expires_at, "must be after start time")
    end
  end
end
