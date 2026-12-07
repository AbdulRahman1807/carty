# frozen_string_literal: true

# A signed-in customer asking to be emailed, once, when a sold-out size is back in stock
# (StockAlertJob sends it). Open until notified_at is set.
class StockAlert < ApplicationRecord
  MAX_OPEN_PER_USER = 50

  belongs_to :user
  belongs_to :product
  belongs_to :product_variant

  validate :variant_belongs_to_product
  validate :under_the_limit, on: :create

  scope :open, -> { where(notified_at: nil) }
  # Open alerts whose size can be bought now: on sale, switched on and in stock.
  scope :ready, lambda {
    open.joins(:product, :product_variant)
        .where(products: { status: "active" }, product_variants: { is_active: true })
        .where("product_variants.stock > 0")
  }

  private

  def variant_belongs_to_product
    errors.add(:product_variant, "doesn't belong to this product") if product_variant && product_variant.product_id != product_id
  end

  def under_the_limit
    errors.add(:base, "You can follow at most #{MAX_OPEN_PER_USER} sizes at a time") if user && user.stock_alerts.open.count >= MAX_OPEN_PER_USER
  end
end
