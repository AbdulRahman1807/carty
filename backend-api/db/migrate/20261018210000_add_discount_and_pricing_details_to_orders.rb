class AddDiscountAndPricingDetailsToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :discount, :decimal, precision: 12, scale: 2, default: 0.0, null: false unless column_exists?(:orders, :discount)
    add_column :orders, :pricing_details, :jsonb, default: {}, null: false unless column_exists?(:orders, :pricing_details)
  end
end
