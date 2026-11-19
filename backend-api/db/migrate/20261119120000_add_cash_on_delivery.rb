# Cash on delivery and refunds made outside Razorpay.
#
# - orders.payment_method: "online" (Razorpay at checkout) or "cash_on_delivery" (the courier
#   collects the total at the door). Every existing order was paid online.
# - payments.provider: who took the money, "razorpay" or "cash_on_delivery". Existing payments
#   all came through Razorpay.
# - refund_operations.refund_method / external_reference: a refund goes back through Razorpay,
#   or, for an order paid in cash, the store pays the customer by UPI, bank transfer or cash
#   and records the transfer's reference (UTR / UPI reference).
# - credit_notes.payment_id / refund_operation_id become optional: a cash-on-delivery order the
#   customer never received (returned to the store by the courier) has its tax invoice
#   reversed by a credit note with no payment or refund behind it.
class AddCashOnDelivery < ActiveRecord::Migration[8.0]
  def up
    execute "UPDATE orders SET payment_method = 'online' WHERE payment_method IS NULL OR payment_method NOT IN ('online', 'cash_on_delivery')"
    change_column_default :orders, :payment_method, from: nil, to: "online"
    change_column_null :orders, :payment_method, false
    add_check_constraint :orders, "payment_method IN ('online', 'cash_on_delivery')", name: "check_orders_payment_method"

    execute "UPDATE payments SET provider = 'razorpay' WHERE provider IS NULL OR provider = 'cod'"
    change_column_default :payments, :provider, from: nil, to: "razorpay"
    change_column_null :payments, :provider, false
    add_check_constraint :payments, "provider IN ('razorpay', 'cash_on_delivery')", name: "check_payments_provider"

    change_table :refund_operations, bulk: true do |t|
      t.string :refund_method, null: false, default: "razorpay"
      t.string :external_reference
    end
    add_check_constraint :refund_operations, "refund_method IN ('razorpay', 'upi', 'bank_transfer', 'cash')",
                         name: "check_refund_operations_refund_method"

    change_column_null :credit_notes, :payment_id, true
    change_column_null :credit_notes, :refund_operation_id, true
    add_check_constraint :credit_notes, "(payment_id IS NULL) = (refund_operation_id IS NULL)",
                         name: "check_credit_notes_refund_has_payment"
  end

  def down
    remove_check_constraint :credit_notes, name: "check_credit_notes_refund_has_payment"
    execute "DELETE FROM credit_notes WHERE refund_operation_id IS NULL"
    change_column_null :credit_notes, :refund_operation_id, false
    change_column_null :credit_notes, :payment_id, false

    remove_check_constraint :refund_operations, name: "check_refund_operations_refund_method"
    change_table :refund_operations, bulk: true do |t|
      t.remove :external_reference
      t.remove :refund_method
    end

    remove_check_constraint :payments, name: "check_payments_provider"
    change_column_null :payments, :provider, true
    change_column_default :payments, :provider, from: "razorpay", to: nil

    remove_check_constraint :orders, name: "check_orders_payment_method"
    change_column_null :orders, :payment_method, true
    change_column_default :orders, :payment_method, from: "online", to: nil
  end
end
