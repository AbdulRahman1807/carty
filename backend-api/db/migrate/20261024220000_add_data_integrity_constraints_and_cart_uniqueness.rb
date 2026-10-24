# db/migrate/20261024220000_add_data_integrity_constraints_and_cart_uniqueness.rb
# frozen_string_literal: true

class AddDataIntegrityConstraintsAndCartUniqueness < ActiveRecord::Migration[8.0]
  def up
    # -------------------------------------------------------------------------
    # 1. Pre-migration Data Sanitization for Cart Items Uniqueness (DATA-03)
    # -------------------------------------------------------------------------
    # Safely merge quantities of any existing duplicate (cart_id, product_variant_id)
    # rows so customer cart data is preserved rather than dropped.
    duplicate_rows = execute(<<-SQL.squish)
      SELECT cart_id, product_variant_id, COUNT(*) as dup_count
      FROM cart_items
      GROUP BY cart_id, product_variant_id
      HAVING COUNT(*) > 1
    SQL

    duplicate_rows.each do |row|
      cart_id = row["cart_id"]
      variant_id = row["product_variant_id"]

      # Find all items for this (cart_id, product_variant_id) pair ordered by id
      items = CartItem.where(cart_id: cart_id, product_variant_id: variant_id).order(:id).to_a
      next if items.size <= 1

      variant = ProductVariant.find_by(id: variant_id)
      prices = items.map(&:price).compact.uniq

      # Detect ambiguous duplicates where different rows recorded different unit prices
      if prices.size > 1
        Rails.logger.warn(
          "[Migration DATA-03] Conflicting unit prices #{prices} detected for duplicate rows in " \
          "cart_id=#{cart_id}, variant_id=#{variant_id}. Resolving to current authoritative " \
          "catalog variant price: #{variant&.price || prices.first}."
        )
      end

      primary_item = items.first
      effective_price = variant&.price || primary_item.price
      combined_qty = items.sum(&:quantity)
      combined_total = (effective_price.to_d * combined_qty).round(2, BigDecimal::ROUND_HALF_UP)

      # Ensure primary item is updated with authoritative variant/product attributes and combined quantity
      primary_item.update_columns(
        product_id: variant&.product_id || primary_item.product_id,
        price: effective_price,
        quantity: combined_qty,
        total: combined_total
      )

      # Permanently remove the redundant duplicate rows now merged into primary_item
      duplicate_ids = items[1..].map(&:id)
      CartItem.where(id: duplicate_ids).delete_all
    end

    # Composite unique index on cart_items (cart_id, product_variant_id)
    add_index :cart_items, [:cart_id, :product_variant_id], unique: true, name: "index_cart_items_on_cart_id_and_product_variant_id"

    # -------------------------------------------------------------------------
    # 2. Database CHECK Constraints (DATA-02)
    # -------------------------------------------------------------------------

    # product_variants: stock >= 0 and price >= 0
    add_check_constraint :product_variants, "stock >= 0", name: "check_product_variants_stock_non_negative"
    add_check_constraint :product_variants, "price >= 0", name: "check_product_variants_price_non_negative"

    # orders: financial amounts must be non-negative
    add_check_constraint :orders, "subtotal >= 0", name: "check_orders_subtotal_non_negative"
    add_check_constraint :orders, "tax >= 0", name: "check_orders_tax_non_negative"
    add_check_constraint :orders, "shipping_fee >= 0", name: "check_orders_shipping_fee_non_negative"
    add_check_constraint :orders, "discount >= 0", name: "check_orders_discount_non_negative"
    add_check_constraint :orders, "total >= 0", name: "check_orders_total_non_negative"

    # order_items: quantity > 0, price >= 0, total >= 0
    add_check_constraint :order_items, "quantity > 0", name: "check_order_items_quantity_positive"
    add_check_constraint :order_items, "price >= 0", name: "check_order_items_price_non_negative"
    add_check_constraint :order_items, "total >= 0", name: "check_order_items_total_non_negative"

    # cart_items: quantity > 0, price >= 0, total >= 0
    add_check_constraint :cart_items, "quantity > 0", name: "check_cart_items_quantity_positive"
    add_check_constraint :cart_items, "price >= 0", name: "check_cart_items_price_non_negative"
    add_check_constraint :cart_items, "total >= 0", name: "check_cart_items_total_non_negative"

    # payments: payment amount must be strictly positive
    add_check_constraint :payments, "amount > 0", name: "check_payments_amount_positive"
  end

  def down
    # -------------------------------------------------------------------------
    # Reversibility Notice:
    # -------------------------------------------------------------------------
    # This rollback reverses all schema-level changes (drops the composite unique index
    # and all CHECK constraints). However, any duplicate cart_items rows that were merged
    # during `up` cannot be reconstructed into separate duplicate rows because redundant
    # rows were permanently consolidated to prevent cart loss.
    remove_check_constraint :payments, name: "check_payments_amount_positive"

    remove_check_constraint :cart_items, name: "check_cart_items_total_non_negative"
    remove_check_constraint :cart_items, name: "check_cart_items_price_non_negative"
    remove_check_constraint :cart_items, name: "check_cart_items_quantity_positive"

    remove_check_constraint :order_items, name: "check_order_items_total_non_negative"
    remove_check_constraint :order_items, name: "check_order_items_price_non_negative"
    remove_check_constraint :order_items, name: "check_order_items_quantity_positive"

    remove_check_constraint :orders, name: "check_orders_total_non_negative"
    remove_check_constraint :orders, name: "check_orders_discount_non_negative"
    remove_check_constraint :orders, name: "check_orders_shipping_fee_non_negative"
    remove_check_constraint :orders, name: "check_orders_tax_non_negative"
    remove_check_constraint :orders, name: "check_orders_subtotal_non_negative"

    remove_check_constraint :product_variants, name: "check_product_variants_price_non_negative"
    remove_check_constraint :product_variants, name: "check_product_variants_stock_non_negative"

    # Remove composite index
    remove_index :cart_items, name: "index_cart_items_on_cart_id_and_product_variant_id"
  end
end
