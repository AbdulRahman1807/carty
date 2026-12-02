require "test_helper"

# Only a customer who has received the product can review it.
class ReviewEligibilityServiceTest < ActiveSupport::TestCase
  include DeliveredOrders

  setup do
    @org = organizations(:default)
    @store = @org
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  def order_for(user, product: @product, variant: @variant, status: "delivered", payment_status: "paid", delivered: true)
    order = Order.new(org_id: @org.id, user: user, shipping_address: "{}", status: status, payment_status: payment_status)
    order.order_items.build(product: product, product_variant: variant, price: 29.99, quantity: 1, total: 29.99)
    order.save!
    order.update_columns(delivered_at: 2.days.ago) if delivered
    order
  end

  test "a delivered order of the product qualifies, even if it was later refunded" do
    order_for(@user)
    assert ReviewEligibilityService.verified_purchase?(user: @user, product: @product)

    Order.where(user_id: @user.id).update_all(payment_status: "refunded", status: "returned")
    assert ReviewEligibilityService.verified_purchase?(user: @user, product: @product), "they still received it"
  end

  test "an order that hasn't been delivered doesn't qualify, however far along" do
    [["confirmed", "paid"], ["processing", "paid"], ["shipped", "paid"], ["pending", "unpaid"],
     ["cancelled", "paid"], ["payment_requires_review", "paid"],].each do |status, payment_status|
      order = order_for(@user, status: status, payment_status: payment_status, delivered: false)
      assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product), "#{status} order shouldn't qualify"
      order.destroy
    end
  end

  test "another product's order, or another customer's, doesn't qualify" do
    other_category = Category.create!(name: "Gear", organization: @org)
    other_product = Product.new(name: "Backpack", organization: @org, category: other_category, status: "active")
    other_variant = other_product.variants.build(name: "Large", price: 80.0, stock: 10, sku: "BP-1")
    other_product.save!
    order_for(@user, product: other_product, variant: other_variant)
    order_for(users(:staff))

    assert_not ReviewEligibilityService.verified_purchase?(user: @user, product: @product)
  end

  test "check says why someone can't review, and nothing when they can" do
    guest = User.create!(email_address: "guest-orders+default@example.local", password: "password123", role: "customer", organization: @org)
    other_store = Organization.create!(name: "Other Store", slug: "other-store-reviews")
    outsider = User.create!(email_address: "outsider@example.com", password: "password123", role: "customer", organization: other_store)

    reasons = {
      nil => :not_signed_in, guest => :guest, users(:staff) => :store_team, users(:admin) => :store_team,
      outsider => :wrong_store, @user => :not_purchased,
    }
    reasons.each { |user, reason| assert_equal reason, ReviewEligibilityService.check(user: user, product: @product).reason, reason.to_s }

    order_for(@user)
    assert ReviewEligibilityService.check(user: @user, product: @product).allowed?

    Review.create!(product: @product, user: @user, rating: 5, body: "Great")
    assert_equal :already_reviewed, ReviewEligibilityService.check(user: @user, product: @product).reason
  end

  test "check_order says why an order's product can't be reviewed" do
    order = delivered_order
    assert ReviewEligibilityService.check_order(order: order, product: @product).allowed?

    closed = User.create!(email_address: "gone@example.com", password: "password123", role: "customer", organization: @org)
    closed.update_columns(deleted_at: Time.current)
    undelivered = delivered_order(email: "n@example.com")
    undelivered.update_columns(delivered_at: nil)
    {
      account_closed: delivered_order(user: closed, email: "gone@example.com"),
      store_team: delivered_order(user: users(:staff), email: "staff@example.com"),
      not_delivered: undelivered,
    }.each do |reason, candidate|
      assert_equal reason, ReviewEligibilityService.check_order(order: candidate, product: @product).reason, reason.to_s
    end

    other = Product.create!(org_id: @org.id, name: "Other", category: categories(:clothing), status: "active", variants_attributes: [{ name: "One", sku: "OTH-1", price: 5, stock: 1 }])
    assert_equal :not_in_order, ReviewEligibilityService.check_order(order: delivered_order(email: "o@example.com"), product: other).reason

    @product.update!(status: "inactive")
    assert_equal :product_unavailable, ReviewEligibilityService.check_order(order: delivered_order(email: "p@example.com"), product: @product).reason
  end

  test "check_order lets a guest review once per product, and an account once per product across orders" do
    guest_order = delivered_order
    Review.create!(product: @product, order: guest_order, rating: 5, body: "Great")
    assert_equal :already_reviewed, ReviewEligibilityService.check_order(order: guest_order, product: @product).reason
    assert_equal :already_reviewed, ReviewEligibilityService.check_order(order: delivered_order(email: "RIYA@example.com"), product: @product).reason

    customer = users(:customer)
    first = delivered_order(user: customer, email: customer.email_address)
    Review.create!(product: @product, order: first, user: customer, rating: 4, body: "Good")
    later = delivered_order(user: customer, email: customer.email_address)
    assert_equal :already_reviewed, ReviewEligibilityService.check_order(order: later, product: @product).reason
  end

  test "delivered_order_for finds the delivered order that lets an account review" do
    customer = users(:customer)
    assert_nil ReviewEligibilityService.delivered_order_for(user: customer, product: @product)

    delivered_order(user: customer, email: customer.email_address, delivered: 20.days.ago)
    latest = delivered_order(user: customer, email: customer.email_address, delivered: 2.days.ago)

    assert_equal latest, ReviewEligibilityService.delivered_order_for(user: customer, product: @product)
  end

  test "every reason has a message for the shopper" do
    %i[not_signed_in guest store_team wrong_store not_purchased already_reviewed not_delivered not_in_order product_unavailable account_closed].each do |reason|
      assert ReviewEligibilityService::MESSAGES[reason].present?, reason.to_s
    end
  end
end
