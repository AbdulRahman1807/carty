require "test_helper"

# What ends up in the owner's activity log (ActivityEvent), and who can read it.
class ActivityLogTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @org = organizations(:default)
    @owner = users(:admin)
    @staff = users(:staff)
    @customer = users(:customer)
    @owner_headers = auth_headers_for(@owner)
    @variant = product_variants(:tshirt_medium)
  end

  def paid_order(status: "confirmed")
    order = Order.create!(user: @customer, organization: @org, shipping_address: { email: @customer.email_address }.to_json)
    order.order_items.create!(product: @variant.product, product_variant: @variant, product_name: "Tee", price: 500, quantity: 2, total: 1000)
    order.update_columns(status: status, payment_status: "paid", total: 1000, subtotal: 1000,
                         invoice_number: "LOG/#{SecureRandom.hex(3)}", invoiced_at: Time.current)
    order.payments.create!(provider: "razorpay", payment_reference: "order_log_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_log_#{SecureRandom.hex(4)}", amount: 1000, currency: "INR", status: "completed")
    order
  end

  def update_settings(params)
    patch api_v1_admin_storefront_config_url, params: params, headers: @owner_headers, as: :json
  end

  # ------------------------------------------------------------------ settings

  test "a settings change is logged with the old and new value of each field" do
    update_settings(business_settings: { gst_state: "Karnataka", invoice_prefix: "CTY" },
                    storefront_config: { legal: { legal_entity_name: "Carty Retail LLP" } })
    assert_response :success

    event = ActivityEvent.last
    assert_equal ["settings.updated", @owner.id], [event.action, event.actor_id]
    assert_equal({ "from" => "Maharashtra", "to" => "Karnataka" }, event.changes_made["business_settings.gst_state"])
    assert_equal({ "from" => "INV", "to" => "CTY" }, event.changes_made["business_settings.invoice_prefix"], "a default counts as the old value")
    assert_equal({ "from" => "Carty", "to" => "Carty Retail LLP" }, event.changes_made["storefront_config.legal.legal_entity_name"])
    assert_equal "127.0.0.1", event.ip_address
  end

  test "saving the whole settings form logs only the field that changed, not defaults being written out" do
    get api_v1_admin_storefront_config_url, headers: @owner_headers, as: :json
    current = response.parsed_body["data"]
    window = current["business_settings"]["return_window_days"].to_i

    update_settings(storefront_config: current["storefront_config"].except(*StoreTheme::KEYS),
                    business_settings: current["business_settings"].merge("return_window_days" => window + 1))
    assert_response :success

    event = ActivityEvent.last
    assert_equal({ "business_settings.return_window_days" => { "from" => window, "to" => window + 1 } }, event.changes_made)
  end

  test "saving settings without changing anything logs nothing, and a refused change isn't logged" do
    assert_no_difference("ActivityEvent.count") do
      update_settings(business_settings: { gst_state: "Maharashtra" })
      assert_response :success

      update_settings(business_settings: { return_window_days: 500 })
      assert_response :unprocessable_entity
    end
  end

  test "the store's status can only change through publish and unpublish" do
    update_settings(status: "archived")
    assert_response :unprocessable_entity
    assert @org.reload.published?
  end

  test "publishing and unpublishing are logged once each" do
    @org.update!(status: "draft", storefront_config: {
      "legal" => { "legal_entity_name" => "Carty Retail LLP", "registered_address" => "1 MG Road, Pune",
                   "customer_support_email" => "help@carty.test", "grievance_officer" => { "name" => "Meera" }, },
    })

    headers = @owner_headers
    post api_v1_admin_storefront_publish_url, headers: headers, as: :json
    assert_response :success
    post api_v1_admin_storefront_publish_url, headers: headers, as: :json
    post api_v1_admin_storefront_unpublish_url, headers: headers, as: :json
    assert_response :success

    assert_equal %w[store.published store.unpublished], ActivityEvent.where(org_id: @org.id).order(:id).pluck(:action)
  end

  # ------------------------------------------------------------------ money

  test "a refund issued by hand is logged with its amount and reason" do
    payment = paid_order.payments.last
    post api_v1_payments_refund_url, params: { payment_id: payment.id, idempotency_key: "log_manual_refund_1", amount: 250, reason: "Damaged box" },
                                     headers: @owner_headers, as: :json
    assert_response :success

    event = ActivityEvent.find_by!(action: "payment.refunded")
    assert_equal payment, event.subject
    assert_equal({ "amount" => "250.00", "currency" => "INR", "reason" => "Damaged box", "order_number" => payment.order.order_number,
                   "refund_operation_id" => payment.refund_operations.last.id, }, event.metadata)

    assert_no_difference("ActivityEvent.count", "retrying the same refund logs nothing new") do
      post api_v1_payments_refund_url, params: { payment_id: payment.id, idempotency_key: "log_manual_refund_1", amount: 250 },
                                       headers: @owner_headers, as: :json
    end
  end

  test "a cancellation by the store is logged with its refund; the refund itself isn't logged twice" do
    order = paid_order
    patch api_v1_order_url(order), params: { order: { status: "cancelled" }, notes: "Out of stock" }, headers: auth_headers_for(@staff), as: :json
    assert_response :success
    perform_enqueued_jobs(only: CancellationRefundJob)

    event = ActivityEvent.find_by!(action: "order.cancelled")
    assert_equal [@staff.id, "staff", order], [event.actor_id, event.actor_role, event.subject]
    assert_equal({ "reason" => "Out of stock", "refund_amount" => "1000.00" }, event.metadata)
    assert_not ActivityEvent.exists?(action: "payment.refunded")
  end

  test "a customer cancelling their own order isn't in the log" do
    order = Order.create!(user: @customer, organization: @org, shipping_address: "{}")
    patch cancel_api_v1_order_url(order), headers: auth_headers_for(@customer), as: :json
    assert_response :success
    assert_not ActivityEvent.exists?(action: "order.cancelled")
  end

  test "a received return is logged with its refund, noting when it differs from the items' value" do
    order = paid_order(status: "delivered")
    order.update_columns(delivered_at: 1.day.ago)
    order_return = OrderReturnService.request_return!(order: order, user: @customer, reason: "Too small")
    OrderReturnService.approve!(order_return: order_return, admin: @staff)
    value = order_return.reload.refund_amount

    OrderReturnService.receive_and_complete!(order_return: order_return, admin: @staff, refund_amount: value - 100)

    event = ActivityEvent.find_by!(action: "return.completed")
    assert_equal order_return, event.subject
    assert_equal ActivityEvent.money(value - 100), event.metadata["refund_amount"]
    assert_equal ActivityEvent.money(value), event.metadata["calculated_refund_amount"]
  end

  test "resolving a payment review is logged" do
    order = paid_order(status: "payment_requires_review")
    patch api_v1_order_url(order), params: { order: { status: "confirmed" }, notes: "Stock checked" }, headers: @owner_headers, as: :json
    assert_response :success

    event = ActivityEvent.find_by!(action: "payment_review.resolved")
    assert_equal({ "status" => { "from" => "payment_requires_review", "to" => "confirmed" } }, event.changes_made)
    assert_equal({ "notes" => "Stock checked" }, event.metadata)
  end

  # ------------------------------------------------------------------ reading the log

  test "the owner reads the log newest first and can filter it" do
    ActivityEvent.record!(action: "store.published", actor: @owner, subject: @org)
    ActivityEvent.record!(action: "team.invited", actor: @owner, subject: @staff)

    get api_v1_admin_activity_events_url, headers: @owner_headers, as: :json
    assert_response :success
    body = response.parsed_body["data"]
    assert_equal %w[team.invited store.published], body["data"].pluck("action")
    assert_equal "Invited a team member", body["data"].first["description"]
    assert_equal 2, body["meta"]["total_count"]

    get api_v1_admin_activity_events_url(category: "store"), headers: @owner_headers, as: :json
    assert_equal %w[store.published], response.parsed_body["data"]["data"].pluck("action")
  end

  # The log's filters are lists of actions, so an action left off them can't be filtered to.
  test "every recorded action is under one of the filters" do
    recorded = Rails.root.glob("app/controllers/**/*.rb").flat_map do |path|
      File.read(path).scan(/action: "([a-z_]+\.[a-z_]+)"/).flatten
    end

    assert_empty recorded.uniq - Api::V1::Admin::ActivityEventsController::CATEGORIES.values.flatten
  end
end
