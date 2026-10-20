# app/models/order_item.rb
class OrderItem < ApplicationRecord
  belongs_to :order
  belongs_to :product
  belongs_to :product_variant, optional: true

  validates :price, numericality: { greater_than: 0 }
  validates :quantity, numericality: { greater_than: 0 }
  validate :product_matches_order_organization
  validate :variant_matches_product

  before_validation :copy_product_name
  before_save :calculate_total
  after_save :update_order_totals
  after_destroy :update_order_totals

  private

  def product_matches_order_organization
    return unless order && product
    if order.org_id != product.org_id
      errors.add(:product, "must belong to the order's store")
    end
  end

  def variant_matches_product
    return unless product && product_variant
    if product_variant.product_id != product.id
      errors.add(:product_variant, "must belong to the selected product")
    end
  end

  def calculate_total
    self.total = (price.to_d * quantity.to_i).round(2, BigDecimal::ROUND_HALF_UP)
  end

  def copy_product_name
    self.product_name ||= product.name if product
  end

  def update_order_totals
    order.send(:recalculate_totals) if order
  end
end