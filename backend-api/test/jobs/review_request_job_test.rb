# frozen_string_literal: true

require "test_helper"

# The hourly job that asks customers to review what was delivered a week ago: one email per order,
# to everyone who qualifies, and never to anyone who shouldn't be asked.
class ReviewRequestJobTest < ActiveJob::TestCase
  include DeliveredOrders

  setup do
    @store = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    ActionMailer::Base.deliveries.clear
  end

  def run_job
    perform_enqueued_jobs { ReviewRequestJob.perform_now }
  end

  def asked_orders
    NotificationDelivery.where(notification_type: "review_request").pluck(:record_id)
  end

  test "an order delivered a week ago is asked, once, with a link that opens its review page" do
    order = delivered_order

    run_job
    run_job

    assert_equal [order.id], asked_orders
    mail = ActionMailer::Base.deliveries.sole
    assert_equal ["riya@example.com"], mail.to
    assert_equal "How was your order from Carty?", mail.subject
    token = mail.text_part.body.to_s[%r{/review-order/(\S+)}, 1]
    assert_equal order, Order.find_by_token_for(:review_request, CGI.unescape(token))
  end

  test "the window is 7 to 30 days after delivery" do
    too_soon = delivered_order(delivered: 6.days.ago + 1.hour)
    just_right = delivered_order(delivered: 7.days.ago - 1.minute, email: "a@example.com")
    oldest = delivered_order(delivered: 30.days.ago + 1.hour, email: "b@example.com")
    too_old = delivered_order(delivered: 30.days.ago - 1.hour, email: "c@example.com")

    run_job

    assert_equal [just_right.id, oldest.id].sort, asked_orders.sort
    assert_not_includes asked_orders, too_soon.id
    assert_not_includes asked_orders, too_old.id
  end

  test "only orders that are delivered, and still delivered, are asked" do
    %w[shipped confirmed cancelled return_requested return_approved returned].each_with_index do |status, index|
      delivered_order(status: status, email: "other#{index}@example.com")
    end

    run_job

    assert_empty asked_orders
  end

  test "a store that switched review requests off, or isn't published, isn't asked" do
    order = delivered_order
    @store.update!(business_settings: @store.business_settings.merge("review_requests_enabled" => false))
    run_job
    assert_empty asked_orders

    @store.update!(business_settings: @store.business_settings.merge("review_requests_enabled" => true))
    @store.update_columns(status: "draft")
    run_job
    assert_empty asked_orders

    @store.update_columns(status: "published")
    run_job
    assert_equal [order.id], asked_orders
  end

  test "a store saved with an off value other than false isn't asked either" do
    delivered_order
    @store.update_columns(business_settings: @store.business_settings.merge("review_requests_enabled" => "0"))

    run_job

    assert_empty asked_orders
  end

  test "an order whose products are all reviewed already, or no longer on sale, isn't asked" do
    reviewed = delivered_order(email: "a@example.com")
    Review.create!(product: @product, order: reviewed, org_id: @store.id, rating: 5, body: "Great")
    gone = delivered_order(email: "b@example.com")
    @product.update!(status: "inactive")

    run_job

    assert_empty asked_orders
    assert reviewed.present? && gone.present?
  end

  test "orders of the store's own team, closed accounts and orders without an email are left out" do
    delivered_order(user: users(:staff), email: "staff@example.com")
    closed = User.create!(email_address: "closed@example.com", password: "password123", role: "customer", organization: @store)
    delivered_order(user: closed, email: "closed@example.com")
    closed.update_columns(deleted_at: Time.current)
    no_email = delivered_order(email: "")

    run_job

    assert_empty asked_orders
    assert no_email.present?
  end

  test "everyone who qualifies is asked, whatever the order was worth" do
    customer = users(:customer)
    cheap = delivered_order(user: customer, email: customer.email_address)
    pricey = delivered_order(email: "big@example.com")
    pricey.update_columns(total: 250_000)

    run_job

    assert_equal [cheap.id, pricey.id].sort, asked_orders.sort
  end

  test "the job runs hourly" do
    entry = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true).dig("production", "request_reviews")

    assert_equal ["ReviewRequestJob", "every 1 hour"], entry.values_at("class", "schedule")
  end
end
