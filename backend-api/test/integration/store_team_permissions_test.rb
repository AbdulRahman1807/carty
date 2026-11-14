require "test_helper"

# What owners and staff can do in the admin panel. Staff run the shop day to day (catalogue,
# orders, shipping, cancellations, returns, reviews); settings, the team, the activity log,
# refunds issued by hand and payment reviews are the owner's.
class StoreTeamPermissionsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:default)
    @owner = users(:admin)
    @staff = users(:staff)
    @customer = users(:customer)
    @variant = product_variants(:tshirt_medium)
  end

  def paid_order(status: "confirmed")
    order = Order.create!(user: @customer, organization: @org, shipping_address: { email: @customer.email_address }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: 500, quantity: 2, total: 1000)
    order.update_columns(status: status, payment_status: "paid", total: 1000, subtotal: 1000,
                         invoice_number: "PERM/#{SecureRandom.hex(3)}", invoiced_at: Time.current)
    order.payments.create!(provider: "razorpay", payment_reference: "order_perm_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_perm_#{SecureRandom.hex(4)}", amount: 1000, currency: "INR", status: "completed")
    order
  end

  # ------------------------------------------------------------------ owner-only endpoints

  OWNER_ONLY = [
    [:get, "/api/v1/admin/storefront/config"],
    [:patch, "/api/v1/admin/storefront/config", { storefront_config: { tagline: "Staff was here" } }],
    [:post, "/api/v1/admin/storefront/publish"],
    [:post, "/api/v1/admin/storefront/unpublish"],
    [:get, "/api/v1/admin/payment_status"],
    [:get, "/api/v1/admin/launch_checklist"],
    [:get, "/api/v1/admin/payment_reviews"],
    [:get, "/api/v1/admin/refunds"],
    [:get, "/api/v1/admin/team_members"],
    [:post, "/api/v1/admin/team_members", { team_member: { email_address: "friend@example.com", role: "owner" } }],
    [:get, "/api/v1/admin/activity_events"],
    [:get, "/api/v1/health?diagnostics=true"],
  ].freeze

  test "staff and customers are refused every owner-only endpoint" do
    [@staff, @customer].each do |user|
      OWNER_ONLY.each do |verb, path, params|
        send(verb, path, params: params, headers: auth_headers_for(user), as: :json)
        assert_response :forbidden, "#{user.role} must not reach #{verb.upcase} #{path}"
      end
    end
    assert_not_equal "Staff was here", @org.reload.storefront_config.to_h["tagline"]
    assert_not User.exists?(email_address: "friend@example.com")
  end

  test "the owner reaches every owner-only endpoint" do
    OWNER_ONLY.select { |verb, _| verb == :get }.each do |_verb, path|
      get path, headers: auth_headers_for(@owner), as: :json
      assert_response :success, "owner must reach GET #{path}"
    end
  end

  test "staff can't issue a refund by hand" do
    payment = paid_order.payments.last
    post api_v1_payments_refund_url, params: { payment_id: payment.id, idempotency_key: "perm_staff_refund_1", amount: 100 },
                                     headers: auth_headers_for(@staff), as: :json

    assert_response :forbidden
    assert_empty payment.refund_operations.reload
  end

  test "staff can't resolve a payment review, but the owner can" do
    order = paid_order(status: "payment_requires_review")
    patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: auth_headers_for(@staff), as: :json
    assert_response :forbidden
    assert_equal "payment_requires_review", order.reload.status

    patch api_v1_order_url(order), params: { order: { status: "confirmed" } }, headers: auth_headers_for(@owner), as: :json
    assert_response :success
    assert_equal "confirmed", order.reload.status
  end

  # ------------------------------------------------------------------ what staff can do

  test "staff can see the dashboard, catalogue, orders and customers" do
    %w[/api/v1/dashboard /api/v1/products /api/v1/categories /api/v1/orders /api/v1/users /api/v1/order_returns /api/v1/reviews].each do |path|
      get path, headers: auth_headers_for(@staff), as: :json
      assert_response :success, "staff must reach GET #{path}"
    end
  end

  test "customers can't see the dashboard" do
    get api_v1_dashboard_url, headers: auth_headers_for(@customer), as: :json
    assert_response :forbidden
  end

  test "staff can edit the catalogue" do
    product = @variant.product
    patch api_v1_product_url(product), params: { product: { name: "Renamed by staff" } }, headers: auth_headers_for(@staff), as: :json
    assert_response :success
    assert_equal "Renamed by staff", product.reload.name
  end

  test "staff can ship an order and cancel a paid one, which refunds it automatically" do
    order = paid_order
    patch ship_api_v1_order_url(order), params: { carrier_name: "Delhivery", tracking_number: "DL123" }, headers: auth_headers_for(@staff), as: :json
    assert_response :success
    assert_equal "shipped", order.reload.status

    other = paid_order
    assert_enqueued_with(job: CancellationRefundJob, args: [other.id, @staff.id]) do
      patch api_v1_order_url(other), params: { order: { status: "cancelled" }, notes: "Customer called" }, headers: auth_headers_for(@staff), as: :json
    end
    assert_response :success
    assert_equal "cancelled", other.reload.status
  end

  test "staff receive a return for its value or less, and only the owner can refund more" do
    order = paid_order(status: "delivered")
    order.update_columns(delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")
    patch approve_api_v1_order_return_url(order_return), headers: auth_headers_for(@staff), as: :json
    assert_response :success

    value = order_return.reload.refund_amount
    patch receive_api_v1_order_return_url(order_return), params: { refund_amount: value + 1 }, headers: auth_headers_for(@staff), as: :json
    assert_response :forbidden
    assert_equal "approved", order_return.reload.status

    patch receive_api_v1_order_return_url(order_return), params: { refund_amount: value + 1 }, headers: auth_headers_for(@owner), as: :json
    assert_response :success
    assert_equal value + 1, order_return.reload.refund_amount
  end

  test "staff can preview the store while it is a draft" do
    @org.update!(status: "draft")
    preview = { "X-Preview-Store-Slug" => @org.slug }
    get api_v1_products_url, headers: auth_headers_for(@staff).merge(preview), as: :json
    assert_response :success

    get api_v1_products_url, headers: auth_headers_for(@customer).merge(preview), as: :json
    assert_response :not_found
  end
end
