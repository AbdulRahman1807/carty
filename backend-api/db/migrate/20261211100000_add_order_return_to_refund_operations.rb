# frozen_string_literal: true

# Which return a refund is for, so its GST credit note reverses the returned lines' own tax
# (CreditNoteIssuer) rather than a share of every line on the invoice.
class AddOrderReturnToRefundOperations < ActiveRecord::Migration[8.1]
  def change
    add_reference :refund_operations, :order_return, foreign_key: true, index: true, null: true
  end
end
