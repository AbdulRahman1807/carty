require "test_helper"

# Only a customer who has received the product can review it.
class ReviewEligibilityServiceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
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

  test "every reason has a message for the shopper" do
    %i[not_signed_in guest store_team wrong_store not_purchased already_reviewed].each do |reason|
      assert ReviewEligibilityService::MESSAGES[reason].present?, reason.to_s
    end
  end
end
