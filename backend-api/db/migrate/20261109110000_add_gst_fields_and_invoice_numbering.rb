class AddGstFieldsAndInvoiceNumbering < ActiveRecord::Migration[8.0]
  def change
    # Per-product GST classification (nil rate = store default rate).
    add_column :products, :gst_rate, :decimal, precision: 6, scale: 4
    add_column :products, :hsn_code, :string
    add_check_constraint :products, "gst_rate IS NULL OR (gst_rate >= 0 AND gst_rate <= 0.40)", name: "check_products_gst_rate_range"

    # Snapshot of the GST classification at purchase time (needed for invoices).
    add_column :order_items, :gst_rate, :decimal, precision: 6, scale: 4
    add_column :order_items, :hsn_code, :string

    # Sequential, per-financial-year GST invoice numbers.
    add_column :orders, :invoice_number, :string
    add_column :orders, :invoiced_at, :datetime
    add_index :orders, [:org_id, :invoice_number], unique: true, where: "invoice_number IS NOT NULL"

    # One gapless series per store, document type (tax invoice / credit note) and financial year.
    create_table :invoice_sequences do |t|
      t.bigint :org_id, null: false
      t.string :document_type, null: false, default: "invoice"
      t.string :fiscal_year, null: false
      t.integer :last_number, null: false, default: 0
      t.timestamps
    end
    add_index :invoice_sequences, [:org_id, :document_type, :fiscal_year], unique: true, name: "index_invoice_sequences_unique_series"
    add_foreign_key :invoice_sequences, :organizations, column: :org_id
  end
end
