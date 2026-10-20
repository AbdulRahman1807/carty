# app/mailers/customer_mailer.rb
class CustomerMailer < ApplicationMailer

  # 1. Order confirmation after verified payment
  def order_confirmation(order)
    @order = order
    @customer_name = order.customer_name
    @items = order.order_items.includes(:product, :product_variant)
    @payment = order.payments.where(status: "completed").last
    @store_name = order.organization&.name || "Carty"

    mail(
      to: order.customer_email,
      subject: "Order Confirmed: ##{order.order_number} - #{@store_name}"
    )
  end

  # 2. Payment failure and retry guidance
  def payment_failed(order, payment)
    @order = order
    @payment = payment
    @customer_name = order.customer_name
    @store_name = order.organization&.name || ENV.fetch("STORE_NAME", "Carty")
    @error_message = payment&.gateway_response&.dig("error", "description") ||
                     payment&.gateway_response&.dig("description") ||
                     "Payment authorization could not be completed"

    if order.expires_at.present? && order.expires_at > Time.current
      @minutes_remaining = [((order.expires_at - Time.current) / 60).round, 1].max
    else
      @minutes_remaining = 0
    end

    mail(
      to: order.customer_email,
      subject: "Payment Action Needed: Order ##{order.order_number} - #{@store_name}"
    )
  end

  # 3. Payment requiring manual review (e.g. late payment captured after expiration, or amount discrepancy)
  def payment_requires_review(order, payment)
    @order = order
    @payment = payment
    @customer_name = order.customer_name
    @store_name = order.organization&.name || ENV.fetch("STORE_NAME", "Carty")
    @gateway_ref = payment&.gateway_payment_id || payment&.payment_reference

    mail(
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
    @store_name = order.organization&.name || ENV.fetch("STORE_NAME", "Carty")

    mail(
      to: order.customer_email,
      subject: "Refund Processed: Order ##{order.order_number} - #{@store_name}"
    )
  end

  # 5. Email verification token delivery
  def email_verification(user, raw_token)
    @user = user
    @token = raw_token
    @customer_name = user.name.presence || "Customer"
    @store_name = user.organization&.name || ENV.fetch("STORE_NAME", "Carty")
    client_url = ENV["FRONTEND_URL"].presence || (Rails.env.production? ? "#{ENV.fetch('APP_PROTOCOL', 'https')}://#{ENV.fetch('APP_HOST', 'cartyshop.store')}" : "http://localhost:5173")
    @verification_url = "#{client_url}/verify-email/#{raw_token}"

    mail(
      to: user.email_address,
      subject: "Verify your email address - #{@store_name}"
    )
  end
end
