# app/models/order_item.rb
class OrderItem < ApplicationRecord
  belongs_to :order
  belongs_to :product
  belongs_to :product_variant, optional: true

  validates :price, numericality: { greater_than: 0 }
  validates :quantity, numericality: { greater_than: 0 }

  before_validation :copy_product_name
  before_save :calculate_total
  after_save :update_order_totals
  after_destroy :update_order_totals

  private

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