# What the customer wrote with a return request, kept apart from the staff's notes (which
# approving, rejecting or receiving the return may set).
class AddCustomerNoteToOrderReturns < ActiveRecord::Migration[8.0]
  def change
    add_column :order_returns, :customer_note, :text
  end
end
