# app/models/coupon_redemption.rb
# frozen_string_literal: true

class CouponRedemption < ApplicationRecord
  STATUSES = %w[reserved confirmed released].freeze

  belongs_to :coupon
  belongs_to :order
  belongs_to :user

  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :discount_amount, numericality: { greater_than_or_equal_to: 0 }
  validates :order_id, uniqueness: true

  scope :reserved, -> { where(status: "reserved") }
  scope :confirmed, -> { where(status: "confirmed") }
  scope :released, -> { where(status: "released") }
  scope :active, -> { where(status: %w[reserved confirmed]) }

  def reserved?
    status == "reserved"
  end

  def confirmed?
    status == "confirmed"
  end

  def released?
    status == "released"
  end

  def confirm!
    with_lock do
      return true if confirmed?
      return false if released?

      update!(status: "confirmed")
      Coupon.increment_counter(:redemptions_count, coupon_id)
      true
    end
  end

  def release!
    with_lock do
      return true if released?

      prev_status = status
      update!(status: "released")
      if prev_status == "confirmed"
        Coupon.where(id: coupon_id).where("redemptions_count > 0").update_all("redemptions_count = redemptions_count - 1")
      end
      true
    end
  end
end
