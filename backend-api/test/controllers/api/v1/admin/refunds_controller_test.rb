# test/controllers/api/v1/admin/refunds_controller_test.rb
# frozen_string_literal: true

require "test_helper"

class Api::V1::Admin::RefundsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @org_a = organizations(:default) # Carty
    @org_b = Organization.find_or_create_by!(slug: "boutique-b-refunds") do |org|
      org.name = "Boutique B Refunds"
      org.is_active = true
    end

    @admin_a = User.create!(
      name: "Admin Org A",
      email_address: "admin_a_refunds@example.com",
      password: "password123",
      role: "owner",
      organization: @org_a,
      email_verified_at: Time.current
    )

    @admin_b = User.create!(
      name: "Admin Org B",
      email_address: "admin_b_refunds@example.com",
      password: "password123",
      role: "owner",
      organization: @org_b,
      email_verified_at: Time.current
    )

    @customer_a = User.create!(
      name: "Customer Org A",
      email_address: "customer_a_refunds@example.com",
      password: "password123",
      role: "customer",
      organization: @org_a
    )

    @order_a = Order.create!(
      organization: @org_a,
      user: @customer_a,
      order_number: "ORD-ADM-A-#{SecureRandom.hex(4)}",
      status: "pending",
      payment_status: "paid",
      total: 1000.0
    )

    @payment_a = Payment.create!(
      order: @order_a,
      amount: 1000.0,
      currency: "INR",
      status: "completed",
      provider: "razorpay",
      gateway_payment_id: "pay_admin_test_#{SecureRandom.hex(4)}"
    )

    @refund_first = RefundOperation.create!(
      payment: @payment_a,
      amount: 400.0,
      currency: "INR",
      status: "reconciliation_needed",
      gateway_refund_id: "rfnd_test_a1_#{SecureRandom.hex(4)}",
      reason: "Customer partial return",
      idempotency_key: "idem_a1_#{SecureRandom.hex(6)}",
      requires_manual_review: true,
      manual_review_reason: "Provider status ambiguous",
      financial_discrepancy: false,
      discrepancy_amount: 0.0
    )

    @refund_second = RefundOperation.create!(
      payment: @payment_a,
      amount: 600.0,
      currency: "INR",
      status: "processed",
      gateway_refund_id: "rfnd_test_a2_#{SecureRandom.hex(4)}",
      reason: "Customer balance return",
      idempotency_key: "idem_a2_#{SecureRandom.hex(6)}",
      requires_manual_review: false,
      financial_discrepancy: true,
      discrepancy_amount: 100.0
    )

    # Org B fixture for multi-tenancy verification
    @order_b = Order.create!(
      organization: @org_b,
      user: @admin_b,
      order_number: "ORD-ADM-B-#{SecureRandom.hex(4)}",
      status: "pending",
      payment_status: "paid",
      total: 500.0
    )

    @payment_b = Payment.create!(
      order: @order_b,
      amount: 500.0,
      currency: "INR",
      status: "completed",
      provider: "razorpay",
      gateway_payment_id: "pay_admin_b_#{SecureRandom.hex(4)}"
    )

    @refund_b = RefundOperation.create!(
      payment: @payment_b,
      amount: 500.0,
      currency: "INR",
      status: "submitted",
      idempotency_key: "idem_b_#{SecureRandom.hex(6)}"
    )
  end

  # =========================================================================
  # 1. Authentication and Authorization Guard
  # =========================================================================

  test "unauthenticated access to admin refunds is rejected" do
    get "/api/v1/admin/refunds"
    assert_response :unauthorized
  end

  test "customer access to admin refunds is forbidden" do
    get "/api/v1/admin/refunds", headers: auth_headers_for(@customer_a)
    assert_response :forbidden
  end

  # =========================================================================
  # 2. Index Endpoint Scoping and Filtering
  # =========================================================================

  test "admin can list refunds strictly scoped to their organization" do
    get "/api/v1/admin/refunds", headers: auth_headers_for(@admin_a)
    assert_response :ok

    json = response.parsed_body
    assert json["success"]
    items = json["data"]["data"]

    refund_ids = items.pluck("id")
    assert_includes refund_ids, @refund_first.id
    assert_includes refund_ids, @refund_second.id
    assert_not_includes refund_ids, @refund_b.id

    assert_equal 2, json["data"]["meta"]["total_count"]
  end

  test "admin can filter refunds by status" do
    get "/api/v1/admin/refunds", params: { status: "processed" }, headers: auth_headers_for(@admin_a)
    assert_response :ok

    json = response.parsed_body
    items = json["data"]["data"]
    assert_equal 1, items.size
    assert_equal @refund_second.id, items.first["id"]
  end

  test "admin can filter refunds by financial_discrepancy" do
    get "/api/v1/admin/refunds", params: { financial_discrepancy: "true" }, headers: auth_headers_for(@admin_a)
    assert_response :ok

    json = response.parsed_body
    items = json["data"]["data"]
    assert_equal 1, items.size
    assert_equal @refund_second.id, items.first["id"]
    assert items.first["financial_discrepancy"]
    assert_equal "100.0", items.first["discrepancy_amount"].to_s
  end

  test "admin can filter refunds by requires_manual_review" do
    get "/api/v1/admin/refunds", params: { requires_manual_review: "true" }, headers: auth_headers_for(@admin_a)
    assert_response :ok

    json = response.parsed_body
    items = json["data"]["data"]
    assert_equal 1, items.size
    assert_equal @refund_first.id, items.first["id"]
    assert items.first["requires_manual_review"]
    assert_equal "Provider status ambiguous", items.first["manual_review_reason"]
  end

  # =========================================================================
  # 3. Async Reconciliation Trigger Endpoint (HTTP 202 Accepted)
  # =========================================================================

  test "admin can trigger async reconciliation for a refund operation" do
    assert_enqueued_with(job: RefundReconciliationJob, args: [@refund_first.id]) do
      post "/api/v1/admin/refunds/#{@refund_first.id}/reconcile", headers: auth_headers_for(@admin_a)
    end

    assert_response :accepted
    json = response.parsed_body
    assert json["success"]
    assert_equal @refund_first.id, json["data"]["id"]
    assert_match(/Reconciliation initiated/i, json["message"])
  end

  test "cross-tenant reconciliation attempt returns 404 not found" do
    # Admin A attempts to reconcile Admin B's refund
    post "/api/v1/admin/refunds/#{@refund_b.id}/reconcile", headers: auth_headers_for(@admin_a)
    assert_response :not_found
  end

  test "customer cannot trigger refund reconciliation" do
    post "/api/v1/admin/refunds/#{@refund_first.id}/reconcile", headers: auth_headers_for(@customer_a)
    assert_response :forbidden
  end

  def stuck_refund(status: "reconciliation_needed")
    RefundOperation.create!(payment: @payment_a, amount: 250.0, currency: "INR", status: status,
                            idempotency_key: "stuck_#{SecureRandom.hex(6)}", created_at: 2.hours.ago)
  end

  def razorpay_listing(*items)
    gateway = Object.new
    gateway.define_singleton_method(:configured?) { true }
    gateway.define_singleton_method(:fetch_all_payment_refunds) do |**|
      RazorpayGateway::PaginationResult.new(items: items, complete: true, item_count: items.size, page_count: 1,
                                            safety_cap_reached: false, failure_reason: nil)
    end
    gateway
  end

  test "the owner can mark a refund Razorpay never received as failed, which frees its amount" do
    op = stuck_refund
    reserved = @payment_a.reload.total_reserved_refund_amount

    RazorpayGateway.stub(:for_store, razorpay_listing) do
      post "/api/v1/admin/refunds/#{op.id}/mark_failed", headers: auth_headers_for(@admin_a), as: :json
    end

    assert_response :success
    assert_equal "failed", op.reload.status
    assert_equal reserved - 250, @payment_a.reload.total_reserved_refund_amount
    assert ActivityEvent.exists?(action: "refund.marked_failed", subject: op)
  end

  test "a refund Razorpay has is not marked failed" do
    op = stuck_refund
    found = { "id" => "rfnd_exists", "status" => "processed", "notes" => { "idempotency_key" => op.idempotency_key } }

    RazorpayGateway.stub(:for_store, razorpay_listing(found)) do
      post "/api/v1/admin/refunds/#{op.id}/mark_failed", headers: auth_headers_for(@admin_a), as: :json
    end

    assert_response :unprocessable_entity
    assert_equal "reconciliation_needed", op.reload.status
  end

  test "only a refund stuck without a Razorpay id can be marked failed, and only by the owner" do
    processed = stuck_refund(status: "processed")
    post "/api/v1/admin/refunds/#{processed.id}/mark_failed", headers: auth_headers_for(@admin_a), as: :json
    assert_response :unprocessable_entity

    post "/api/v1/admin/refunds/#{stuck_refund.id}/mark_failed", headers: auth_headers_for(users(:staff)), as: :json
    assert_response :forbidden
  end

  # =========================================================================
  # 4. OrderBlueprint Admin View Enhancement
  # =========================================================================

  test "OrderBlueprint in admin view includes payments and refund operations" do
    order_json = OrderBlueprint.render_as_json(@order_a, view: :admin)

    assert order_json.key?("payments"), "OrderBlueprint must contain payments in admin view"
    assert order_json.key?("refund_operations"), "OrderBlueprint must contain refund_operations in admin view"

    payments = order_json["payments"]
    assert_equal 1, payments.size
    payment_data = payments.first
    assert_equal @payment_a.id, payment_data["id"]
    assert_equal false, payment_data["financial_discrepancy"]

    refund_ops = order_json["refund_operations"]
    assert_equal 2, refund_ops.size
    reconciliation_needed_op = refund_ops.find { |r| r["id"] == @refund_first.id }
    assert reconciliation_needed_op["requires_manual_review"]
    assert_equal "Provider status ambiguous", reconciliation_needed_op["manual_review_reason"]

    discrepancy_op = refund_ops.find { |r| r["id"] == @refund_second.id }
    assert discrepancy_op["financial_discrepancy"]
    assert_equal "100.0", discrepancy_op["discrepancy_amount"].to_s
  end
end
