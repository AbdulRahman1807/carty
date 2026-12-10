# Preview staff emails at http://localhost:3000/rails/mailers/store_mailer
# Uses the most recent real records in the development database (read-only).
class StoreMailerPreview < ActionMailer::Preview
  def new_order = StoreMailer.new_order(paid_order, to: recipients)
  def payment_review = StoreMailer.payment_review(paid_order, reason: "late_payment_after_release", to: recipients)
  def duplicate_payment = StoreMailer.duplicate_payment(paid_order.payments.last, to: recipients)

  def return_requested
    order_return = OrderReturn.order(:created_at).last || raise("Request a return in development first")
    StoreMailer.return_requested(order_return, to: recipients)
  end

  def refund_attention
    refund_op = RefundOperation.where(status: %w[failed reconciliation_needed]).order(:created_at).last ||
                raise("Have a refund fail or await reconciliation in development first")
    StoreMailer.refund_attention(refund_op, to: recipients)
  end

  private

  def paid_order
    Order.where.not(invoice_number: nil).order(:created_at).last || Order.order(:created_at).last ||
      raise("Place an order in development first")
  end

  def recipients
    paid_order.organization.order_notification_recipients.presence || ["orders@example.com"]
  end
end
