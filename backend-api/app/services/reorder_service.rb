# frozen_string_literal: true

# "Buy again": puts what an order contained back into the customer's cart. Only what can be bought
# today goes in (product on sale, size switched on, in stock), up to the stock left; everything else is
# reported back by name so the customer knows what's missing. Prices are today's, as for any cart line.
class ReorderService
  Result = Struct.new(:added, :skipped, keyword_init: true)

  def self.call(cart:, order:)
    new(cart, order).call
  end

  def initialize(cart, order)
    @cart = cart
    @order = order
  end

  def call
    added = []
    skipped = []

    @cart.with_lock do
      wanted.each do |variant_id, lines|
        quantity = lines.sum(&:quantity)
        first = lines.first
        name = first.product_name.presence || first.product&.name
        variant = first.product_variant
        label = { product_name: name, variant_name: variant&.name }

        reason = unavailable_reason(first.product, variant)
        next skipped << label.merge(reason: reason) if reason

        variant.lock!
        item = @cart.cart_items.find_or_initialize_by(product_id: first.product_id, product_variant_id: variant_id)
        room = variant.stock - (item.persisted? ? item.quantity : 0)
        next skipped << label.merge(reason: "All #{variant.stock} in stock are already in your cart") if room <= 0

        taken = [quantity, room].min
        item.quantity = (item.persisted? ? item.quantity : 0) + taken
        item.save!
        added << label.merge(quantity: taken)
        skipped << label.merge(reason: "Only #{taken} of #{quantity} are in stock") if taken < quantity
      end

      # Lines whose size no longer exists can't be matched to anything to buy.
      @order.order_items.select { |line| line.product_variant_id.nil? }.each do |line|
        skipped << { product_name: line.product_name.presence || line.product&.name, variant_name: nil, reason: "No longer sold" }
      end
    end

    Result.new(added: added, skipped: skipped)
  end

  private

  # The order's lines, one entry per size (an order can list the same one twice), in ascending
  # variant order: stock rows are always locked in that order (see OrderPlacement), so a reorder
  # and an order for the same sizes can't each hold one row and wait for the other.
  def wanted
    @order.order_items.includes(:product, :product_variant).reject { |line| line.product_variant_id.nil? }
          .group_by(&:product_variant_id).sort.to_h
  end

  def unavailable_reason(product, variant)
    return "No longer sold" if product.nil? || variant.nil? || product.status != "active" || !variant.is_active?

    "Out of stock" if variant.stock <= 0
  end
end
