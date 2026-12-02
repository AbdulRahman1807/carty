# frozen_string_literal: true

# Delivered orders, for tests of reviewing what was delivered (review requests and their link).
module DeliveredOrders
  def guest_account
    @guest_account ||= User.find_or_create_by!(email_address: "guest-orders+#{@store.slug}@example.local", org_id: @store.id) do |user|
      user.password = "password123"
      user.role = "customer"
    end
  end

  # An order of the product, delivered `delivered_at` ago by default a guest's, to riya@example.com.
  # also: more products in the same order.
  def delivered_order(user: guest_account, email: "riya@example.com", delivered: 8.days.ago, status: "delivered", product: @product, variant: @variant, also: [])
    address = { full_name: "Riya Kumari Sen", email: email, phone: "9876543210", address: "12 MG Road", city: "Pune", state: "Maharashtra", zip_code: "411001" }
    order = Order.new(org_id: @store.id, user: user, shipping_address: address.to_json, status: status, payment_status: "paid")
    order.order_items.build(product: product, product_variant: variant, price: 29.99, quantity: 1, total: 29.99)
    also.each { |extra| order.order_items.build(product: extra, product_variant: extra.variants.first, price: 5, quantity: 1, total: 5) }
    order.save!
    order.update_columns(delivered_at: delivered)
    order
  end

  def review_link_token(order)
    order.generate_token_for(:review_request)
  end
end
