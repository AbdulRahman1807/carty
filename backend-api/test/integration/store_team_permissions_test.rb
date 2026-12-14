require "test_helper"

# What owners and staff can do in the admin panel. Staff run the shop day to day (catalogue,
# orders, shipping, cancellations, returns, reviews); settings, the team, the activity log,
# refunds issued by hand and payment reviews are the owner's.
class StoreTeamPermissionsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TestImages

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
    [:delete, "/api/v1/admin/storefront/logo"],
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

  # ------------------------------------------------------------------ store-team-only endpoints

  # Requests staff may make, each with fresh records so one row's delete doesn't affect another:
  # [verb, path, params, a check that the request changed nothing].
  def store_team_requests
    category = Category.create!(name: "Hats #{SecureRandom.hex(3)}", organization: @org)
    product = Product.create!(name: "Cap #{SecureRandom.hex(3)}", organization: @org, category: categories(:clothing), status: "active",
                              variants_attributes: [{ name: "One size", sku: "CAP-#{SecureRandom.hex(4)}", price: 10, stock: 1 }])
    to_approve = requested_return
    to_reject = requested_return
    collection = Collection.create!(name: "Picks #{SecureRandom.hex(3)}", organization: @org)
    banners = Array.new(2) { banner }
    announcement = Announcement.create!(organization: @org, message: "Sale")
    new_name = "New #{SecureRandom.hex(3)}"
    kept, dropped = Array.new(2) { ProductField.create!(organization: @org, label: "Field #{SecureRandom.hex(3)}", kind: "text") }
    categories(:clothing).category_product_fields.find_or_create_by!(product_field: kept)
    field_ids = ProductField.where(org_id: @org.id).ids

    [
      [:post, "/api/v1/categories", { category: { name: new_name } }, -> { assert_not Category.exists?(name: new_name) }],
      [:delete, "/api/v1/categories/#{category.id}", nil, -> { assert Category.exists?(category.id) }],
      [:delete, "/api/v1/products/#{product.id}", nil, -> { assert Product.exists?(product.id) }],
      [:patch, "/api/v1/order_returns/#{to_approve.id}/approve", nil, -> { assert_equal "requested", to_approve.reload.status }],
      [:patch, "/api/v1/order_returns/#{to_reject.id}/reject", { reason: "Worn" }, -> { assert_equal "requested", to_reject.reload.status }],
      [:get, "/api/v1/admin/collections/#{collection.id}"],
      [:post, "/api/v1/admin/collections", { collection: { name: new_name } }, -> { assert_not Collection.exists?(name: new_name) }],
      [:patch, "/api/v1/admin/collections/#{collection.id}", { collection: { name: new_name } }, -> { assert_not_equal new_name, collection.reload.name }],
      [:patch, "/api/v1/admin/banners/#{banners[0].id}", { banner: { title: new_name } }, -> { assert_not_equal new_name, banners[0].reload.title }],
      [:put, "/api/v1/admin/banners/reorder", { ids: banners.map(&:id).reverse }, -> { assert_equal([0, 1], banners.map { |b| b.reload.position }) }],
      [:delete, "/api/v1/admin/banners/#{banners[1].id}", nil, -> { assert Banner.exists?(banners[1].id) }],
      [:get, "/api/v1/admin/announcements"],
      [:patch, "/api/v1/admin/announcements/#{announcement.id}", { announcement: { message: new_name } }, -> { assert_equal "Sale", announcement.reload.message }],
      [:delete, "/api/v1/admin/announcements/#{announcement.id}", nil, -> { assert Announcement.exists?(announcement.id) }],
      [:get, "/api/v1/admin/homepage"],
      [:get, "/api/v1/admin/store_pages"],
      [:get, "/api/v1/admin/product_fields"],
      [:put, "/api/v1/admin/product_fields/reorder", { ids: field_ids.reverse }, -> { assert_equal field_ids.sort, ProductField.where(org_id: @org.id).ordered.ids.sort }],
      [:post, "/api/v1/admin/product_fields", { product_field: { label: new_name, kind: "text" } }, -> { assert_not ProductField.exists?(label: new_name) }],
      [:patch, "/api/v1/admin/product_fields/#{kept.id}", { product_field: { label: "#{new_name} 2" } }, -> { assert_not_equal "#{new_name} 2", kept.reload.label }],
      [:delete, "/api/v1/admin/product_fields/#{dropped.id}", nil, -> { assert ProductField.exists?(dropped.id) }],
      [:get, "/api/v1/admin/categories/#{categories(:clothing).id}/product_fields"],
      [:put, "/api/v1/admin/categories/#{categories(:clothing).id}/product_fields", { ids: categories(:clothing).category_product_fields.map(&:product_field_id) }],
    ]
  end

  def requested_return
    order = paid_order(status: "delivered")
    order.update_columns(delivered_at: 1.day.ago)
    OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")
  end

  def banner
    banner = Banner.new(organization: @org, title: "Banner", position: Banner.where(org_id: @org.id).count)
    banner.image.attach(io: StringIO.new(generated_image_bytes(1800, 700)), filename: "banner.jpg", content_type: "image/jpeg")
    banner.tap(&:save!)
  end

  test "customers are refused every store-team endpoint, even for their own return, and nothing changes" do
    store_team_requests.each do |verb, path, params, unchanged|
      send(verb, path, params: params, headers: auth_headers_for(@customer), as: :json)
      assert_response :forbidden, "a customer must not reach #{verb.upcase} #{path}"
      unchanged&.call
    end
  end

  test "nobody signed in reaches a store-team endpoint" do
    store_team_requests.each do |verb, path, params, unchanged|
      send(verb, path, params: params, as: :json)
      assert_response :unauthorized, "#{verb.upcase} #{path} must need a sign-in"
      unchanged&.call
    end
  end

  test "staff reach every store-team endpoint with the same requests" do
    store_team_requests.each do |verb, path, params, _unchanged|
      send(verb, path, params: params, headers: auth_headers_for(@staff), as: :json)
      assert_includes 200..299, response.status, "staff must reach #{verb.upcase} #{path}: #{response.body.first(200)}"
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
    %w[/api/v1/dashboard /api/v1/products /api/v1/categories /api/v1/orders /api/v1/users /api/v1/reviews].each do |path|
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
    patch api_v1_order_url(order), params: { order: { status: "shipped", carrier_name: "Delhivery", tracking_number: "DL123" } },
                                   headers: auth_headers_for(@staff), as: :json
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
    # One of the two units, so the payment has more left than the returned item is worth.
    order_return = OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small",
                                                      items_payload: [{ order_item_id: order.order_items.first.id, quantity: 1 }])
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

  test "staff can preview the store while it is a draft, customers can't" do
    @org.update!(status: "draft")
    get api_v1_products_url, headers: auth_headers_for(@staff), as: :json
    assert_response :success

    get api_v1_products_url, headers: auth_headers_for(@customer), as: :json
    assert_response :forbidden
  end
end
