# frozen_string_literal: true

# What the cart page shows before checkout, priced by the server so the browser does no money
# arithmetic: each line at the store's current price, the subtotal, an estimate of shipping
# (ShippingCalculator.estimate: the delivery address is not known yet) and GST, the estimated
# total, and how far the cart is from free shipping. Checkout prices the order again for the
# delivery address (PricingService), and that is the amount charged.
#
# Lines that cannot be bought (unknown, inactive or out of stock) are listed as unavailable and
# left out of the totals, as checkout would refuse them.
class CartSummary
  MAX_LINES = 100
  ZERO = BigDecimal("0")

  # lines: [{ product_variant_id:, quantity: }]
  def self.call(lines:, organization:)
    new(lines, organization).call
  end

  def initialize(lines, organization)
    @organization = organization
    @lines = Array(lines).first(MAX_LINES).filter_map do |line|
      line = line.to_h.symbolize_keys
      variant_id = Integer(line[:product_variant_id].to_s, exception: false)
      quantity = Integer(line[:quantity].to_s, exception: false)
      { product_variant_id: variant_id, quantity: quantity } if variant_id&.positive? && quantity&.positive?
    end
  end

  def call
    variants = ProductVariant.joins(:product).includes(:product)
                             .where(products: { org_id: @organization.id }, id: @lines.map { |l| l[:product_variant_id] })
                             .index_by(&:id)

    summary_lines = @lines.map do |line|
      variant = variants[line[:product_variant_id]]
      available = variant.present? && variant.is_active? && variant.product.status == "active" && variant.stock.to_i.positive?
      {
        product_variant_id: line[:product_variant_id],
        quantity: line[:quantity],
        price: variant&.price,
        total: variant && (variant.price * line[:quantity]).round(2, BigDecimal::ROUND_HALF_UP),
        available: available
      }
    end

    purchasable = summary_lines.select { |l| l[:available] }
    subtotal = purchasable.sum(ZERO) { |l| l[:total] }
    shipping = ShippingCalculator.estimate(subtotal: subtotal, organization: @organization)
    priced = price(purchasable, shipping)

    {
      estimated: true,
      lines: summary_lines,
      subtotal: subtotal,
      shipping_fee: shipping[:shipping_fee],
      tax: priced ? priced[:tax] : ZERO,
      tax_inclusive: priced ? priced[:tax_inclusive] : GstCalculator.prices_include_tax?(@organization),
      total: priced ? priced[:total] : ZERO,
      free_shipping_threshold: shipping[:free_shipping_threshold],
      free_shipping_remaining: shipping[:free_shipping_remaining]
    }
  end

  private

  # GST at each product's rate, on the lines and on the estimated shipping, as checkout computes it.
  def price(purchasable, shipping)
    return nil if purchasable.empty?

    PricingService.calculate(
      items: purchasable.map { |l| { product_variant_id: l[:product_variant_id], quantity: l[:quantity] } },
      organization: @organization,
      shipping_fee: shipping[:shipping_fee],
      shipping_details: { "free_shipping" => shipping[:free_shipping], "rule_applied" => "cart_estimate" }
    )
  end
end
