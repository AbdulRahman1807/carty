# app/mailers/customer_mailer.rb
class CustomerMailer < ApplicationMailer
  # 1. Order confirmation after verified payment
  # An order the store team created for the customer, with a link to pay for it.
  def order_payment_request(order)
    @order = order
    @customer_name = order.customer_name
    @items = order.order_items.includes(:product, :product_variant)
    assign_store(order.organization)

    mail(
      reply_to: @support_email,
      to: order.customer_email,
      subject: "Your order ##{order.order_number} is ready to pay - #{@store_name}"
    )
  end

  def order_confirmation(order)
    @order = order
    @customer_name = order.customer_name
    @items = order.order_items.includes(:product, :product_variant)
    @payment = order.payments.where(status: "completed").last
    assign_store(order.organization)
    attach_invoice(order) unless order.cash_on_delivery?

    mail(
      reply_to: @support_email,
      to: order.customer_email,
      subject: "Order Confirmed: ##{order.order_number} - #{@store_name}"
    )
  end

  # 2. Payment failure and retry guidance
  def payment_failed(order, payment)
    @order = order
    @payment = payment
    @customer_name = order.customer_name
    assign_store(order.organization)
    @error_message = payment&.gateway_response&.dig("error", "description") ||
                     payment&.gateway_response&.dig("description") ||
                     "Payment authorization could not be completed"

    if order.expires_at.present? && order.expires_at > Time.current
      @minutes_remaining = [((order.expires_at - Time.current) / 60).round, 1].max
    else
      @minutes_remaining = 0
    end

    mail(
      reply_to: @support_email,
      to: order.customer_email,
      subject: "Payment Action Needed: Order ##{order.order_number} - #{@store_name}"
    )
  end

  # 3. Payment requiring manual review (e.g. late payment captured after expiration, or amount discrepancy)
  def payment_requires_review(order, payment)
    @order = order
    @payment = payment
    @customer_name = order.customer_name
    assign_store(order.organization)
    @gateway_ref = payment&.gateway_payment_id || payment&.payment_reference

    mail(
      reply_to: @support_email,
      to: order.customer_email,
      subject: "Payment Received - Under Review: Order ##{order.order_number} - #{@store_name}"
    )
  end

  # 4. Refund confirmation after successful processing
  def refund_processed(order, payment, refund_operation)
    @order = order
    @payment = payment
    @refund_operation = refund_operation
    @customer_name = order.customer_name
    assign_store(order.organization)
    attach_credit_note(refund_operation.credit_note)

    mail(
      reply_to: @support_email,
      to: order.customer_email,
      subject: "Refund Processed: Order ##{order.order_number} - #{@store_name}"
    )
  end

  # ---- Fulfilment ----

  # Sent once when the order is marked shipped (OrderFulfillmentService.ship!).
  def order_shipped(order)
    prepare_order(order)
    attach_invoice(order) if order.cash_on_delivery?
    mail(reply_to: @support_email, to: order.customer_email,
         subject: "Order Shipped: ##{order.order_number} - #{@store_name}")
  end

  # A week after delivery (ReviewRequestJob): an invitation to review the order's products, with a
  # signed link that needs no sign-in. Sent once per order, to everyone alike, and it offers no reward.
  def review_request(order)
    @order = order
    @customer_name = order.customer_name
    assign_store(order.organization)
    @products = order.order_items.includes(:product).filter_map(&:product).uniq.select do |product|
      ReviewEligibilityService.check_order(order: order, product: product).allowed?
    end
    @review_url = "#{Rails.configuration.client_url}/review-order/#{ERB::Util.url_encode(order.generate_token_for(:review_request))}"
    mail(reply_to: @support_email, to: order.customer_email, subject: "How was your order from #{@store_name}?")
  end

  # Once, when a sold-out size the customer asked about is back (StockAlertJob). Says nothing is
  # reserved: it can sell out again before they order.
  def back_in_stock(alert)
    @customer_name = alert.user.name.presence || "there"
    @product = alert.product
    @variant = alert.product_variant
    assign_store(alert.product.organization)
    @product_url = "#{Rails.configuration.client_url}/products/#{ERB::Util.url_encode(@product.slug)}"
    mail(reply_to: @support_email, to: alert.user.email_address, subject: "Back in stock: #{@product.name} - #{@store_name}")
  end

  # Sent once when the order is marked delivered (OrderFulfillmentService.deliver!).
  def order_delivered(order)
    prepare_order(order)
    window = order.return_window
    @return_deadline = (order.delivered_at || Time.current) + window if window.positive?
    mail(reply_to: @support_email, to: order.customer_email,
         subject: "Order Delivered: ##{order.order_number} - #{@store_name}")
  end

  # Sent once when a confirmed order is cancelled (OrderCancellationService.cancel!).
  # cancelled_by: "customer" or "store". refund_amount: what the cancellation refunds (the refund
  # itself runs in the background and is confirmed by refund_processed). The store's internal
  # cancellation notes are never shown.
  # undelivered: the courier brought it back (OrderFulfillmentService.return_to_origin!).
  def order_cancelled(order, cancelled_by: nil, refund_amount: nil, undelivered: false)
    prepare_order(order)
    @cancelled_by_customer = cancelled_by.to_s == "customer"
    @undelivered = ActiveModel::Type::Boolean.new.cast(undelivered) == true
    # Paid online: the refund is on its way. A cash-on-delivery order was never paid.
    @was_paid = order.payment_status != "unpaid"
    @refund_amount = refund_amount.present? ? BigDecimal(refund_amount.to_s) : BigDecimal("0")
    mail(reply_to: @support_email, to: order.customer_email,
         subject: "Order Cancelled: ##{order.order_number} - #{@store_name}")
  end

  # ---- Returns (record: OrderReturn) ----

  def return_requested(order_return)
    prepare_return(order_return)
    mail(reply_to: @support_email, to: @order.customer_email,
         subject: "Return Request Received: Order ##{@order.order_number} - #{@store_name}")
  end

  # Approval doesn't mean the goods are back: it tells the customer where to send them.
  def return_approved(order_return)
    prepare_return(order_return)
    @return_address = @store&.effective_storefront_config&.dig("legal", "registered_address").presence
    mail(reply_to: @support_email, to: @order.customer_email,
         subject: "Return Approved: Order ##{@order.order_number} - #{@store_name}")
  end

  # reason: what the store entered when rejecting (OrderReturnService.reject!), meant for the
  # customer. Other admin notes on the return are internal and never shown.
  def return_rejected(order_return, reason: nil)
    prepare_return(order_return)
    @rejection_reason = reason.to_s.strip.presence
    mail(reply_to: @support_email, to: @order.customer_email,
         subject: "Return Request Update: Order ##{@order.order_number} - #{@store_name}")
  end

  # Goods received at the store. The refund of order_return.refund_amount runs in the background
  # (ReturnRefundJob) and is confirmed separately by refund_processed.
  def return_received(order_return)
    prepare_return(order_return)
    mail(reply_to: @support_email, to: @order.customer_email,
         subject: "Return Received: Order ##{@order.order_number} - #{@store_name}")
  end

  # 5. Email verification token delivery
  def email_verification(user, raw_token)
    @user = user
    @token = raw_token
    @customer_name = user.name.presence || "Customer"
    assign_store(user.organization)
    @verification_url = "#{Rails.configuration.client_url}/verify-email/#{raw_token}"

    mail(
      reply_to: @support_email,
      to: user.email_address,
      subject: "Verify your email address - #{@store_name}"
    )
  end

  private

  # The GST tax invoice goes with the email sent when it is issued: the order confirmation for an
  # order paid online, the shipping email for cash on delivery.
  def attach_invoice(order)
    return if order.invoice_number.blank?

    attachments[TaxInvoicePdf.filename(order)] = { mime_type: "application/pdf", content: TaxInvoicePdf.render(order) }
    @invoice_attached = true
  end

  # The GST credit note issued for a refund goes with the refund email.
  def attach_credit_note(credit_note)
    return unless credit_note

    attachments[CreditNotePdf.filename(credit_note)] = { mime_type: "application/pdf", content: CreditNotePdf.render(credit_note) }
    @credit_note = credit_note
  end

  def prepare_order(order)
    @order = order
    @customer_name = order.customer_name
    @order_lines = order.order_items.includes(:product_variant).map do |item|
      { label: item_label(item), quantity: item.quantity, total: item.price.to_d * item.quantity }
    end
    @order_url = customer_order_url(order)
    assign_store(order.organization)
  end

  def prepare_return(order_return)
    @order_return = order_return
    prepare_order(order_return.order)
    @return_lines = order_return.order_return_items.includes(order_item: :product_variant).map do |ret_item|
      { label: item_label(ret_item.order_item), quantity: ret_item.quantity }
    end
  end

  # Store identity for every customer email: never the platform's own name, domain or inbox.
  def assign_store(organization)
    store = organization || Organization.current_store
    @store = store
    @store_name = store&.name.presence || "our store"
    @support_email = store&.support_email
    @store_url = Rails.configuration.client_url
  end
end
