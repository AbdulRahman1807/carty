# frozen_string_literal: true

# orders.invoice_seller: the seller's details as printed on the GST tax invoice (legal name,
# registered address, GSTIN, state), saved when the invoice number is issued. An issued invoice
# must not change, so a later change to the store's legal settings doesn't rewrite it.
# Invoices issued before this column existed are printed with the store's current details.
class AddInvoiceSellerToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :invoice_seller, :jsonb
  end
end
