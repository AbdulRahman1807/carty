class CartItem < ApplicationRecord
  belongs_to :cart
  belongs_to :product
  belongs_to :product_variant

  validates :quantity, numericality: { greater_than: 0 }
  validates :product_variant_id, uniqueness: { scope: :cart_id, message: "item already in cart" }
  validate :product_matches_cart_organization
  validate :variant_matches_product

  before_validation :set_price
  before_save :calculate_total

  private

  def product_matches_cart_organization
    return unless cart && product
    if cart.org_id != product.org_id
      errors.add(:product, "must belong to the cart's store")
    end
  end

  def variant_matches_product
    return unless product && product_variant
    if product_variant.product_id != product.id
      errors.add(:product_variant, "must belong to the selected product")
    end
  end

  def set_price
    # Ensure we use the variant's price.
    # If for some reason product_variant is nil (legacy?), we might need a fallback,
    # but strictly speaking a variant is required for price now.
    self.price = product_variant.price
  end

  def calculate_total
    self.total = (price.to_d * quantity.to_i).round(2, BigDecimal::ROUND_HALF_UP)
  end
end
