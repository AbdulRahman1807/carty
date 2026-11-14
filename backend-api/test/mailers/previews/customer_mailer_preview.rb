# Preview customer emails at http://localhost:3000/rails/mailers/customer_mailer
# Uses the most recent real records in the development database (read-only).
class CustomerMailerPreview < ActionMailer::Preview
  def order_confirmation = CustomerMailer.order_confirmation(paid_order)
  def order_shipped = CustomerMailer.order_shipped(paid_order)
  def order_delivered = CustomerMailer.order_delivered(paid_order)
  def order_cancelled_by_store = CustomerMailer.order_cancelled(paid_order, cancelled_by: "store", refund_amount: paid_order.total)
  def order_cancelled_by_customer = CustomerMailer.order_cancelled(paid_order, cancelled_by: "customer")
  def payment_failed = CustomerMailer.payment_failed(paid_order, paid_order.payments.last)
  def payment_requires_review = CustomerMailer.payment_requires_review(paid_order, paid_order.payments.last)
  def return_requested = CustomerMailer.return_requested(order_return)
  def return_approved = CustomerMailer.return_approved(order_return)
  def return_rejected = CustomerMailer.return_rejected(order_return, reason: "Items show signs of use.")
  def return_received = CustomerMailer.return_received(order_return)

  private

  def paid_order
    Order.where.not(invoice_number: nil).order(:created_at).last || Order.order(:created_at).last ||
      raise("Place an order in development first")
  end

  def order_return
    OrderReturn.order(:created_at).last || raise("Request a return in development first")
  end
end
