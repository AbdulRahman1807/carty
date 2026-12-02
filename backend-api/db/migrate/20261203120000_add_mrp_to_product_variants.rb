# frozen_string_literal: true

# The printed maximum retail price (MRP, inclusive of all taxes) of a variant, shown struck through
# beside the selling price with the discount (Shopify calls this the "compare-at price"). Optional.
# Selling above the MRP isn't allowed, so the price can't be higher than it.
class AddMrpToProductVariants < ActiveRecord::Migration[8.0]
  def change
    add_column :product_variants, :mrp, :decimal, precision: 10, scale: 2
    add_check_constraint :product_variants, "mrp IS NULL OR mrp >= price", name: "check_product_variants_price_within_mrp"
  end
end
