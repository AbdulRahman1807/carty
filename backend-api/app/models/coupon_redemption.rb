# app/models/coupon_redemption.rb
# frozen_string_literal: true

class CouponRedemption < ApplicationRecord
  STATUSES = %w[reserved confirmed released].freeze

  include AASM
  include StatusLifecycle

  # A coupon use (AASM on status; change it through confirm! and release!, see StatusLifecycle):
  # reserved when an order is placed, confirmed when it is paid (counted against the coupon's
  # limit), released when an unpaid order expires or an order is cancelled.
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :reserved, initial: true
    state :confirmed, :released

    event :redeem do
      transitions from: :reserved, to: :confirmed
    end

    event :release_reservation do
      transitions from: %i[reserved confirmed], to: :released
    end
  end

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

  def confirm!
    with_lock do
      return true if confirmed?
      return false if released?

      redeem!
      Coupon.increment_counter(:redemptions_count, coupon_id) # rubocop:disable Rails/SkipsModelValidations -- atomic counter
      true
    end
  end

  def release!
    with_lock do
      return true if released?

      was_confirmed = confirmed?
      release_reservation!
      if was_confirmed
        Coupon.where(id: coupon_id).where("redemptions_count > 0").update_all("redemptions_count = redemptions_count - 1") # rubocop:disable Rails/SkipsModelValidations -- atomic counter, never below zero
      end
      true
    end
  end
end
