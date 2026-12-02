# frozen_string_literal: true

require "test_helper"

# The review request email: an honest invitation with a link that needs no sign-in, no reward, and
# only the products that can still be reviewed.
class ReviewRequestMailTest < ActionMailer::TestCase
  include DeliveredOrders

  setup do
    @store = organizations(:default)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
  end

  test "it names the order and its reviewable products, and links to the review page" do
    order = delivered_order
    mail = CustomerMailer.review_request(order)

    assert_equal ["riya@example.com"], mail.to
    assert_equal "How was your order from Carty?", mail.subject
    [mail.html_part, mail.text_part].each do |part|
      body = part.body.to_s
      assert_includes body, order.order_number
      assert_includes body, @product.name
      assert_includes body, "you don't need to sign in"
      assert_includes body, "We don't offer anything in return for a review"
      assert_includes body, "only email we'll send about reviewing this order"
    end

    token = CGI.unescape(mail.text_part.body.to_s[%r{/review-order/(\S+)}, 1])
    assert_equal order, Order.find_by_token_for(:review_request, token)
    assert_match(%r{\A#{Regexp.escape(Rails.configuration.client_url)}/review-order/}, mail.text_part.body.to_s[%r{http\S+/review-order/\S+}])
  end

  test "products that can't be reviewed any more aren't listed" do
    other = Product.create!(org_id: @store.id, name: "Reviewed Already", category: categories(:clothing), status: "active", variants_attributes: [{ name: "One", sku: "RA-1", price: 5, stock: 1 }])
    order = delivered_order(also: [other])
    Review.create!(product: other, order: order, rating: 5, body: "Already told you")

    body = CustomerMailer.review_request(order).text_part.body.to_s

    assert_includes body, @product.name
    assert_not_includes body, "Reviewed Already"
  end
end
