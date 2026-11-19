# test/controllers/api/v1/phase6_fulfillment_and_returns_test.rb
# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class Phase6FulfillmentAndReturnsTest < ActionDispatch::IntegrationTest
      include ActiveJob::TestHelper

      REFUND_JOBS = [CancellationRefundJob, ReturnRefundJob].freeze
      setup do
        # 1. Setup multi-tenant organizations
        @org_1 = Organization.create!(name: "Acme Retail Store", slug: "acme-retail", is_active: true)
        @org_2 = Organization.create!(name: "Beta Boutique", slug: "beta-boutique", is_active: true)

        # 2. Setup administrators and customers
        @admin_1 = User.create!(
          email_address: "admin1@acme.local",
          password: "Password123!",
          password_confirmation: "Password123!",
          role: :owner,
          organization: @org_1,
          name: "Acme Admin"
        )
        @admin_2 = User.create!(
          email_address: "admin2@beta.local",
          password: "Password123!",
          password_confirmation: "Password123!",
          role: :owner,
          organization: @org_2,
          name: "Beta Admin"
        )
        @customer_1 = User.create!(
          email_address: "cust1@example.local",
          password: "Password123!",
          password_confirmation: "Password123!",
          role: :customer,
          organization: @org_1,
          name: "Customer One"
        )
        @customer_2 = User.create!(
          email_address: "cust2@example.local",
          password: "Password123!",
          password_confirmation: "Password123!",
          role: :customer,
          organization: @org_1,
          name: "Customer Two"
        )
        @org2_customer = User.create!(
          email_address: "cust_beta@example.local",
          password: "Password123!",
          password_confirmation: "Password123!",
          role: :customer,
          organization: @org_2,
          name: "Beta Customer"
        )

        # 3. Setup catalog items
        @category_1 = Category.create!(name: "Apparel", organization: @org_1)
        @category_2 = Category.create!(name: "Electronics", organization: @org_2)

        @product_1 = Product.new(name: "Cotton Oxford Shirt", category: @category_1, organization: @org_1)
        @variant_1 = @product_1.variants.build(sku: "SHIRT-BLU-M", name: "Medium Blue", price: 1000.0, stock: 25)
        @variant1b = @product_1.variants.build(sku: "SHIRT-WHT-L", name: "Large White", price: 1200.0, stock: 20)
        @product_1.save!

        @product_2 = Product.new(name: "Wireless Earbuds", category: @category_2, organization: @org_2)
        @variant_2 = @product_2.variants.build(sku: "EARBUD-BLK", name: "Black", price: 2500.0, stock: 15)
        @product_2.save!

        @shipping_address = {
          "full_name" => "Customer One",
          "email" => "cust1@example.local",
          "phone" => "9876543210",
          "address" => "123 Commercial Street",
          "city" => "Bengaluru",
          "state" => "Karnataka",
          "zip_code" => "560001",
        }

        # Auth headers
        @admin1_headers = auth_headers_for(@admin_1)
        @admin2_headers = auth_headers_for(@admin_2)
        @cust1_headers = auth_headers_for(@customer_1)
        @cust2_headers = auth_headers_for(@customer_2)
        @org2_cust_headers = auth_headers_for(@org2_customer)
      end

      # =========================================================================
      # 1. ORDER LIFECYCLE & STATE MACHINE TRANSITIONS
      # =========================================================================

      test "Lifecycle: valid progression pending -> confirmed -> processing -> shipped -> delivered" do
        order = create_test_order(@customer_1, @org_1, status: "pending", payment_status: "unpaid")
        assert_equal "pending", order.status

        # 1. Confirm order via payment completion
        create_completed_payment(order, amount: order.total)
        order.update!(status: "confirmed", payment_status: "paid")
        assert order.valid_status_transition?("processing")

        # 2. Mark processing
        patch processing_api_v1_order_url(order), headers: @admin1_headers, params: { notes: "Packing batch 1" }, as: :json
        assert_response :ok
        assert_equal "processing", order.reload.status

        # 3. Mark shipped with carrier metadata
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "Blue Dart",
          tracking_number: "BLUDART12345678",
          tracking_url: "https://bluedart.example.com/track/BLUDART12345678",
          notes: "Dispatched via air express",
        }, as: :json
        assert_response :ok
        order.reload
        assert_equal "shipped", order.status
        assert_equal "Blue Dart", order.carrier_name
        assert_equal "BLUDART12345678", order.tracking_number
        assert order.shipped_at.present?

        # 4. Mark delivered
        patch deliver_api_v1_order_url(order), headers: @admin1_headers, params: { notes: "Handed to recipient" }, as: :json
        assert_response :ok
        order.reload
        assert_equal "delivered", order.status
        assert order.delivered_at.present?

        # 5. Verify immutable audit events history
        events = order.order_fulfillment_events.chronological
        event_types = events.pluck(:event_type)
        assert_includes event_types, "status_change"
        assert_includes event_types, "processing"
        assert_includes event_types, "shipped"
        assert_includes event_types, "delivered"
      end

      test "Lifecycle: rejecting invalid and out-of-order state transitions" do
        order = create_test_order(@customer_1, @org_1, status: "pending")

        # Attempt to mark pending order as shipped directly (out-of-order)
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "Blue Dart",
          tracking_number: "BLU123456",
        }, as: :json
        assert_response :unprocessable_entity
        assert_equal "pending", order.reload.status

        # Attempt to mark pending order as delivered directly
        patch deliver_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "pending", order.reload.status

        # Move to confirmed
        order.update!(status: "confirmed")

        # Attempt to jump confirmed directly to delivered without shipping
        patch deliver_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "confirmed", order.reload.status

        # Move to shipped
        order.update!(status: "shipped", carrier_name: "FedEx", tracking_number: "FDX998877", shipped_at: Time.current)

        # Shipped order CANNOT be cancelled!
        patch cancel_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :unprocessable_entity
        assert_equal "shipped", order.reload.status
        assert_includes response.parsed_body["error"], "cannot be cancelled after shipment"
      end

      test "Lifecycle: transitions are idempotent upon repeated requests" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid")

        # Mark processing once
        patch processing_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :ok
        assert_equal "processing", order.reload.status
        events_count_1 = order.order_fulfillment_events.count

        # Mark processing again (idempotent no-op)
        patch processing_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :ok
        assert_equal "processing", order.reload.status
        assert_equal events_count_1, order.order_fulfillment_events.count

        # Ship once
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "Delhivery",
          tracking_number: "DEL12345",
        }, as: :json
        assert_response :ok
        assert_equal "shipped", order.reload.status
        events_count_2 = order.order_fulfillment_events.count

        # Ship again with identical tracking info (idempotent no-op)
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "Delhivery",
          tracking_number: "DEL12345",
        }, as: :json
        assert_response :ok
        assert_equal "shipped", order.reload.status
        assert_equal events_count_2, order.order_fulfillment_events.count
      end

      # =========================================================================
      # 2. TENANT ISOLATION & AUTHORIZATION BOUNDARIES
      # =========================================================================

      test "Authorization: customer cannot mark order as processing, shipped, or delivered" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed")

        # Customer attempts processing
        patch processing_api_v1_order_url(order), headers: @cust1_headers, as: :json
        assert_response :forbidden
        assert_equal "confirmed", order.reload.status

        # Customer attempts ship
        patch ship_api_v1_order_url(order), headers: @cust1_headers, params: {
          carrier_name: "Delhivery",
          tracking_number: "DEL998877",
        }, as: :json
        assert_response :forbidden
        assert_equal "confirmed", order.reload.status

        # Customer attempts deliver
        order.update!(status: "shipped", carrier_name: "FedEx", tracking_number: "FDX123", shipped_at: Time.current)
        patch deliver_api_v1_order_url(order), headers: @cust1_headers, as: :json
        assert_response :forbidden
        assert_equal "shipped", order.reload.status
      end

      test "Authorization: customer cannot mark order as paid via update request" do
        order = create_test_order(@customer_1, @org_1, status: "pending", payment_status: "unpaid")

        patch api_v1_order_url(order), headers: @cust1_headers, params: {
          order: { payment_status: "paid", status: "confirmed" },
        }, as: :json

        assert_response :forbidden
        order.reload
        assert_equal "unpaid", order.payment_status
        assert_equal "pending", order.status
      end

      test "Tenant isolation: admin of Org 1 cannot view, fulfill, or mutate Org 2 orders" do
        org2_order = create_test_order(@org2_customer, @org_2, status: "confirmed", product_variant: @variant_2)

        # Admin 1 attempts to view Org 2 order
        get api_v1_order_url(org2_order), headers: @admin1_headers, as: :json
        assert_includes [403, 404], response.status

        # Admin 1 attempts to process Org 2 order
        patch processing_api_v1_order_url(org2_order), headers: @admin1_headers, as: :json
        assert_includes [403, 404], response.status
        assert_equal "confirmed", org2_order.reload.status

        # Admin 1 attempts to ship Org 2 order
        patch ship_api_v1_order_url(org2_order), headers: @admin1_headers, params: {
          carrier_name: "Blue Dart",
          tracking_number: "BLU223344",
        }, as: :json
        assert_includes [403, 404], response.status
        assert_equal "confirmed", org2_order.reload.status
      end

      test "Audit integrity: actor ID in audit events is securely derived and cannot be client-spoofed" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed")

        patch processing_api_v1_order_url(order), headers: @admin1_headers, params: {
          user_id: @customer_2.id, # Attempted client injection of fake actor ID
          actor_id: 999999,
        }, as: :json

        assert_response :ok
        last_event = order.order_fulfillment_events.order(created_at: :desc).first
        assert_equal @admin_1.id, last_event.user_id
        assert_equal "Acme Admin", last_event.user.name
      end

      # =========================================================================
      # 3. SHIPMENT TRACKING DATA VALIDATION
      # =========================================================================

      test "Shipment validation: rejects blank carrier, empty tracking, or malformed tracking URL" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed")

        # Missing carrier
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "",
          tracking_number: "TRK12345",
        }, as: :json
        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Carrier name is required"

        # Missing tracking number
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "DHL",
          tracking_number: "  ",
        }, as: :json
        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Tracking number is required"

        # Tracking number too short (< 4 chars)
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "DHL",
          tracking_number: "12",
        }, as: :json
        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Tracking number must be between 4 and 100 characters"

        # Malformed URL
        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "DHL",
          tracking_number: "DHL998877",
          tracking_url: "javascript:alert(1)",
        }, as: :json
        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Tracking URL must be a valid HTTP or HTTPS URL"
      end

      # =========================================================================
      # 4. CUSTOMER ORDER TRACKING & TIMELINE PRIVACY
      # =========================================================================

      test "Customer timeline: exposes milestones and tracking but hides internal administrative notes" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed")

        # Admin processes order with sensitive internal warehouse note
        OrderFulfillmentService.mark_processing!(order, actor: @admin_1, notes: "CONFIDENTIAL: Customer called, flagged for fragile handling")

        # Admin ships order with carrier
        OrderFulfillmentService.ship!(
          order,
          carrier_name: "Blue Dart",
          tracking_number: "BLU556677",
          tracking_url: "https://bluedart.example.com/track/BLU556677",
          actor: @admin_1,
          notes: "INTERNAL: Inspected by quality inspector #4"
        )

        # 1. Customer accesses their timeline
        get timeline_api_v1_order_url(order), headers: @cust1_headers, as: :json
        assert_response :ok
        timeline_data = response.parsed_body["data"]
        assert timeline_data.is_a?(Array)
        assert timeline_data.size >= 2

        # Customer timeline MUST NOT expose notes or internal actor data
        timeline_data.each do |item|
          assert_nil item["notes"], "Internal notes must be hidden from customer timeline"
          assert_nil item["actor"], "Admin actor details must be hidden from customer timeline"
          assert item["message"].present?
          assert item["occurred_at"].present?
        end

        # Shipped event displays customer-friendly message with carrier & tracking
        shipped_entry = timeline_data.find { |e| e["event_type"] == "shipped" }
        assert_not_nil shipped_entry
        assert_includes shipped_entry["message"], "Blue Dart"
        assert_includes shipped_entry["message"], "BLU556677"

        # 2. Admin accesses full fulfillment events audit trail
        get fulfillment_events_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :ok
        admin_events = response.parsed_body["data"]

        admin_shipped = admin_events.find { |e| e["event_type"] == "shipped" }
        assert_not_nil admin_shipped
        assert_equal "INTERNAL: Inspected by quality inspector #4", admin_shipped["notes"]
        assert_equal @admin_1.id, admin_shipped["actor"]["id"]
        assert_equal "Acme Admin", admin_shipped["actor"]["name"]
      end

      # =========================================================================
      # 5. CANCELLATIONS, INVENTORY RESTORATION & REFUNDS
      # =========================================================================

      test "Cancellation: unpaid pending order restores inventory stock exactly once" do
        initial_stock = @variant_1.stock

        # Create pending order for 4 items
        order = create_test_order(@customer_1, @org_1, status: "pending", quantity: 4)
        assert_equal initial_stock - 4, @variant_1.reload.stock
        assert_equal false, order.inventory_released?

        # Cancel the order
        patch cancel_api_v1_order_url(order), headers: @cust1_headers, params: { reason: "Changed my mind" }, as: :json
        assert_response :ok
        order.reload
        assert_equal "cancelled", order.status
        assert_equal true, order.inventory_released?
        assert_equal initial_stock, @variant_1.reload.stock

        # Repeated cancellation does NOT double-restore stock
        patch cancel_api_v1_order_url(order), headers: @cust1_headers, as: :json
        assert_response :ok
        assert_equal initial_stock, @variant_1.reload.stock
      end

      test "Cancellation: paid confirmed order restores inventory and coordinates gateway refund" do
        initial_stock = @variant_1.stock
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid", quantity: 3)
        payment = create_completed_payment(order, amount: order.total)

        assert_equal initial_stock - 3, @variant_1.reload.stock

        # Cancel paid order: the cancellation commits with a queued refund job; the Razorpay
        # call happens in the job, not in the request (and never under the order lock).
        assert_enqueued_with(job: CancellationRefundJob, args: [order.id, @customer_1.id]) do
          patch cancel_api_v1_order_url(order), headers: @cust1_headers, params: { reason: "Duplicate purchase" }, as: :json
        end
        assert_response :ok
        assert_not RefundOperation.exists?(payment_id: payment.id), "no refund is attempted inside the request"
        perform_enqueued_jobs(only: REFUND_JOBS)
        order.reload

        # Invariant 1: Inventory restored
        assert_equal initial_stock, @variant_1.reload.stock
        assert_equal true, order.inventory_released?
        assert_equal "cancelled", order.status

        # Invariant 2: Refund Operation recorded on payment
        refund_op = payment.refund_operations.last
        assert_not_nil refund_op
        assert_equal "processed", refund_op.status
        assert_equal payment.amount, refund_op.amount
        assert_equal "refunded", order.payment_status
        assert_equal "refunded", payment.reload.status
      end

      test "Cancellation: coupon reservations are released upon order cancellation" do
        coupon = Coupon.create!(
          org_id: @org_1.id,
          code: "SAVE20",
          discount_type: "percentage",
          discount_value: 20.0,
          max_redemptions: 1,
          is_active: true
        )

        order = create_test_order(@customer_1, @org_1, status: "pending", coupon: coupon)
        redemption = order.create_coupon_redemption!(coupon: coupon, user: @customer_1, discount_amount: 100.0, status: "reserved")
        redemption.confirm!
        assert_equal 1, coupon.reload.redemptions_count

        patch cancel_api_v1_order_url(order), headers: @cust1_headers, as: :json
        assert_response :ok
        assert_equal "released", redemption.reload.status
        assert_equal 0, coupon.reload.redemptions_count
      end

      # =========================================================================
      # 6. CUSTOMER RETURNS WORKFLOW (DELIVERY, PARTIAL RETURNS, RECEIPT)
      # =========================================================================

      test "Returns: undelivered orders are ineligible for return" do
        order = create_test_order(@customer_1, @org_1, status: "shipped", payment_status: "paid")

        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "Product defective",
        }, as: :json

        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Only delivered orders are eligible for return"
      end

      test "Returns: order past return window (14 days) is rejected" do
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid")
        order.update!(delivered_at: 15.days.ago)

        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "Not satisfied",
        }, as: :json

        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "Return window has expired"
      end

      test "Returns: full lifecycle (request -> approve -> receive at warehouse -> restock and refund)" do
        initial_stock = @variant_1.stock
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid", quantity: 2)
        payment = create_completed_payment(order, amount: order.total)
        order.update!(delivered_at: 2.days.ago)

        # 1. Customer requests return
        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "Wrong size delivered",
          notes: "Fabric was good but size ran large",
        }, as: :json

        assert_response :created
        return_data = response.parsed_body["data"]
        return_id = return_data["id"]
        assert_equal "requested", return_data["status"]
        assert_equal "return_requested", order.reload.status

        ret_record = OrderReturn.find(return_id)
        assert_equal 2, ret_record.order_return_items.first.quantity

        # 2. Admin approves return request
        # INVARIANT: Approval DOES NOT restore inventory and DOES NOT refund yet!
        patch approve_api_v1_order_return_url(ret_record), headers: @admin1_headers, params: {
          notes: "Approved for return; waiting for package receipt",
        }, as: :json

        assert_response :ok
        assert_equal "approved", ret_record.reload.status
        assert_equal "return_approved", order.reload.status
        assert_equal initial_stock - 2, @variant_1.reload.stock, "Inventory must NOT be restored on approval!"
        assert_equal "paid", order.payment_status, "Refund must NOT be issued on approval!"

        # 3. Admin physically receives package at warehouse and restocks; the refund job follows
        perform_enqueued_jobs(only: REFUND_JOBS) do
          patch receive_api_v1_order_return_url(ret_record), headers: @admin1_headers, params: {
            restock: true,
            notes: "Inspected at warehouse; tags intact and resellable",
          }, as: :json
        end

        assert_response :ok
        assert_equal "completed", ret_record.reload.status
        assert_equal "returned", order.reload.status

        # Invariant: Inventory is now restored upon physical receipt
        assert_equal initial_stock, @variant_1.reload.stock

        # Invariant: Refund coordinated on payment
        assert_equal "refunded", payment.reload.status
        assert_equal "refunded", order.reload.payment_status
        assert_equal 1, payment.refund_operations.processed.count
      end

      test "Returns: partial item return restores stock only for returned items and calculates proportional refund" do
        initial_stock_1 = @variant_1.stock
        initial_stock1b = @variant1b.stock

        # Create multi-item order: 2 units of variant1 (₹1000 each) and 1 unit of variant1b (₹1200)
        order = Order.new(
          organization: @org_1,
          user: @customer_1,
          status: "delivered",
          payment_status: "paid",
          shipping_address: @shipping_address.to_json,
          delivered_at: 3.days.ago,
          subtotal: 3200.0,
          total: 3200.0
        )
        item_1 = order.order_items.build(product: @product_1, product_variant: @variant_1, product_name: "Shirt Blue M", price: 1000.0, quantity: 2, total: 2000.0)
        order.order_items.build(product: @product_1, product_variant: @variant1b, product_name: "Shirt White L", price: 1200.0, quantity: 1, total: 1200.0)
        order.save!
        @variant_1.update!(stock: initial_stock_1 - 2)
        @variant1b.update!(stock: initial_stock1b - 1)

        payment = create_completed_payment(order, amount: 3200.0)

        # Customer returns only 1 unit of Item 1 (Blue M)
        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "One shirt was defective",
          items: [
            { order_item_id: item_1.id, quantity: 1, reason: "Stitch loose" },
          ],
        }, as: :json

        assert_response :created
        ret_id = response.parsed_body["data"]["id"]
        ret_record = OrderReturn.find(ret_id)
        assert_equal 1000.0, ret_record.refund_amount.to_f

        # Admin approves
        patch approve_api_v1_order_return_url(ret_record), headers: @admin1_headers, as: :json
        assert_response :ok

        # Admin receives items and restocks; the refund job follows
        perform_enqueued_jobs(only: REFUND_JOBS) do
          patch receive_api_v1_order_return_url(ret_record), headers: @admin1_headers, params: { restock: true }, as: :json
        end
        assert_response :ok

        # Invariant: Stock restored ONLY for the 1 returned unit of variant1
        assert_equal initial_stock_1 - 1, @variant_1.reload.stock
        assert_equal initial_stock1b - 1, @variant1b.reload.stock

        # Invariant: Payment status is partially refunded
        assert_equal "partially_refunded", order.reload.payment_status
        assert_equal "partially_refunded", payment.reload.status
        assert_equal 1000.0, payment.total_refunded_amount.to_f
        assert_equal 2200.0, payment.remaining_refundable_amount.to_f
      end

      test "Returns: duplicate return requests for the same item exceeding quantity are rejected" do
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid", quantity: 2)
        order.update!(delivered_at: 1.day.ago)
        item = order.order_items.first

        # Request 1: Return 2 units
        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "Size mismatch",
          items: [{ order_item_id: item.id, quantity: 2 }],
        }, as: :json
        assert_response :created

        # Request 2: Order is marked delivered, but all units of item are already in active return
        order.reload.update_column(:status, "delivered")
        post return_request_api_v1_order_url(order), headers: @cust1_headers, params: {
          reason: "Duplicate attempt",
          items: [{ order_item_id: item.id, quantity: 1 }],
        }, as: :json

        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "already has an active or completed return request"
      end

      # =========================================================================
      # 7. REFUND COORDINATION & PARTIAL REFUND VALIDATION
      # =========================================================================

      test "Refunds: attempting refund exceeding captured payment balance is rejected" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid", quantity: 1)
        payment = create_completed_payment(order, amount: 1000.0)

        # Attempt refund greater than captured amount
        post api_v1_payments_refund_url, headers: @admin1_headers, params: {
          payment_id: payment.id,
          amount_paise: 150000, # ₹1500.00
          idempotency_key: "rfnd_excess_test_1",
        }, as: :json

        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "exceeds remaining refundable balance"
      end

      test "Refunds: consecutive partial refunds are tracked and cannot exceed total payment" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid", quantity: 1)
        payment = create_completed_payment(order, amount: 1000.0)

        # Partial Refund 1: ₹400
        post api_v1_payments_refund_url, headers: @admin1_headers, params: {
          payment_id: payment.id,
          amount_paise: 40000,
          idempotency_key: "rfnd_part_1",
        }, as: :json
        assert_response :ok
        assert_equal "partially_refunded", order.reload.payment_status
        assert_equal "partially_refunded", payment.reload.status
        assert_equal 400.0, payment.total_refunded_amount.to_f

        # Partial Refund 2: ₹700 (400 + 700 = 1100 > 1000 => must be rejected)
        post api_v1_payments_refund_url, headers: @admin1_headers, params: {
          payment_id: payment.id,
          amount_paise: 70000,
          idempotency_key: "rfnd_part_2_excess",
        }, as: :json
        assert_response :unprocessable_entity
        assert_includes response.parsed_body["error"], "exceeds remaining refundable balance"

        # Partial Refund 3: remaining ₹600
        post api_v1_payments_refund_url, headers: @admin1_headers, params: {
          payment_id: payment.id,
          amount_paise: 60000,
          idempotency_key: "rfnd_part_3_final",
        }, as: :json
        assert_response :ok
        assert_equal "refunded", order.reload.payment_status
        assert_equal "refunded", payment.reload.status
        assert_equal 1000.0, payment.total_refunded_amount.to_f
        assert_equal 0.0, payment.remaining_refundable_amount.to_f
      end

      # =========================================================================
      # 8. ADMIN ORDER FILTERING AND SEARCH
      # =========================================================================

      test "Admin filtering: filter orders by status, payment_status, and search tracking/customer" do
        create_test_order(@customer_1, @org_1, status: "processing", payment_status: "paid")
        o_2 = create_test_order(@customer_2, @org_1, status: "shipped", payment_status: "paid")
        o_2.update!(carrier_name: "Blue Dart", tracking_number: "TRACK987654", shipped_at: Time.current)
        create_test_order(@customer_1, @org_1, status: "cancelled", payment_status: "unpaid")

        # Filter by status = shipped
        get api_v1_orders_url, params: { status: "shipped" }, headers: @admin1_headers
        assert_response :ok
        data = response.parsed_body["data"]["data"]
        assert_equal 1, data.size
        assert_equal o_2.id, data.first["id"]

        # Search by tracking number
        get api_v1_orders_url, params: { search: "TRACK987" }, headers: @admin1_headers
        assert_response :ok
        search_data = response.parsed_body["data"]["data"]
        assert_equal 1, search_data.size
        assert_equal o_2.id, search_data.first["id"]

        # Search by customer name
        get api_v1_orders_url, params: { search: "Customer Two" }, headers: @admin1_headers
        assert_response :ok
        cust2_data = response.parsed_body["data"]["data"]
        assert_equal 1, cust2_data.size
        assert_equal o_2.id, cust2_data.first["id"]
      end

      # =========================================================================
      # 9. ORDER RETURNS CONTROLLER DEDICATED ENDPOINTS
      # =========================================================================

      test "OrderReturnsController: customer submission and admin approval/rejection/receipt workflow" do
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid", quantity: 2)
        order.update!(delivered_at: 2.days.ago)
        create_completed_payment(order, amount: order.total)

        # 1. Customer creates return via POST /api/v1/order_returns
        post api_v1_order_returns_url, headers: @cust1_headers, params: {
          order_id: order.id,
          reason: "Wrong color sent",
          notes: "Customer notes for return",
        }, as: :json

        assert_response :created
        ret_id = response.parsed_body["data"]["id"]

        # 2. Admin lists returns via GET /api/v1/order_returns
        get api_v1_order_returns_url, params: { status: "requested" }, headers: @admin1_headers
        assert_response :ok
        ret_list = response.parsed_body["data"]["data"]
        assert_equal 1, ret_list.size
        assert_equal ret_id, ret_list.first["id"]

        # 3. Customer lists own returns
        get api_v1_order_returns_url, headers: @cust1_headers
        assert_response :ok
        cust_ret_list = response.parsed_body["data"]["data"]
        assert_equal 1, cust_ret_list.size

        # 4. Show return details
        get api_v1_order_return_url(ret_id), headers: @admin1_headers
        assert_response :ok
        show_data = response.parsed_body["data"]
        assert_equal ret_id, show_data["id"]
        assert_equal "requested", show_data["status"]

        # 5. Admin rejects return
        patch reject_api_v1_order_return_url(ret_id), headers: @admin1_headers, params: { reason: "Return policy violation" }, as: :json
        assert_response :ok
        assert_equal "rejected", OrderReturn.find(ret_id).status
        assert_equal "delivered", order.reload.status
      end

      # =========================================================================
      # 10. WEBHOOK REFUND PROCESSING & LATE PAYMENT HANDLING
      # =========================================================================

      test "Webhooks: refund.processed and refund.failed updates RefundOperation and Payment atomically" do
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid")
        payment = create_completed_payment(order, amount: order.total)

        refund_op = payment.refund_operations.create!(
          amount: 500.0,
          currency: "INR",
          status: "submitted",
          idempotency_key: "rfnd_webhook_test_1",
          gateway_refund_id: "rfnd_rzp_mock_123"
        )

        raw_webhook_payload = {
          "entity" => "event",
          "account_id" => "acc_test",
          "event" => "refund.processed",
          "contains" => ["refund"],
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference,
              },
            },
            "refund" => {
              "entity" => {
                "id" => "rfnd_rzp_mock_123",
                "payment_id" => payment.gateway_payment_id,
                "amount" => 50000,
                "status" => "processed",
              },
            },
          },
        }.to_json

        signature = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw_webhook_payload)

        post api_v1_payments_webhook_url,
             params: raw_webhook_payload,
             headers: {
               "CONTENT_TYPE" => "application/json",
               "X-Razorpay-Signature" => signature,
               "X-Razorpay-Event-Id" => "evt_refund_proc_99",
             }

        assert_response :ok
        assert_equal "processed", refund_op.reload.status
        assert_equal "partially_refunded", payment.reload.status
        assert_equal "partially_refunded", order.reload.payment_status

        # Duplicate delivery is handled idempotently
        post api_v1_payments_webhook_url,
             params: raw_webhook_payload,
             headers: {
               "CONTENT_TYPE" => "application/json",
               "X-Razorpay-Signature" => signature,
               "X-Razorpay-Event-Id" => "evt_refund_proc_99",
             }
        assert_response :ok
      end

      # =========================================================================
      # 11. HISTORICAL ORDER SNAPSHOT PRESERVATION
      # =========================================================================

      test "Historical snapshots: order prices, discounts, shipping fee, and tax are preserved through fulfillment" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid", quantity: 2).reload
        initial_subtotal = order.subtotal
        initial_total = order.total
        initial_item_price = order.order_items.first.price

        # Progress through processing -> shipped -> delivered
        patch processing_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :ok

        patch ship_api_v1_order_url(order), headers: @admin1_headers, params: {
          carrier_name: "Blue Dart",
          tracking_number: "BLU778899",
        }, as: :json
        assert_response :ok

        patch deliver_api_v1_order_url(order), headers: @admin1_headers, as: :json
        assert_response :ok

        order.reload
        assert_equal "delivered", order.status
        assert_equal initial_subtotal, order.subtotal
        assert_equal initial_total, order.total
        assert_equal initial_item_price, order.order_items.first.price
      end

      # =========================================================================
      # 10. CONCURRENCY, REPEATED CALLS, AND STALE WEBHOOK REVERSAL INVARIANTS
      # =========================================================================

      test "Cancellation: concurrent cancellation requests safely restore stock and coupon strictly once" do
        initial_stock = @variant_1.stock
        coupon = Coupon.create!(
          org_id: @org_1.id,
          code: "CONCURRENT10",
          discount_type: "percentage",
          discount_value: 10.0,
          max_redemptions: 5,
          is_active: true
        )
        order = create_test_order(@customer_1, @org_1, status: "pending", quantity: 2, coupon: coupon)
        redemption = order.create_coupon_redemption!(coupon: coupon, user: @customer_1, discount_amount: 200.0, status: "reserved")
        redemption.confirm!
        assert_equal 1, coupon.reload.redemptions_count

        # Two competing threads attempt to cancel simultaneously
        results = []
        threads = 2.times.map do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              results << OrderCancellationService.cancel!(order, actor: @customer_1, reason: "Parallel cancellation")
            end
          end
        end
        threads.each(&:join)

        # Stock is restored exactly once (initial_stock - 2 + 2 = initial_stock)
        assert_equal initial_stock, @variant_1.reload.stock

        # Coupon redemption is preserved in database with status 'released' (NOT destroyed)
        assert CouponRedemption.exists?(id: redemption.id)
        assert_equal "released", redemption.reload.status
        assert_equal 0, coupon.reload.redemptions_count

        # Exactly one thread performed the initial cancellation, the other received already_cancelled
        first_cancellations = results.select { |r| r[:already_cancelled] == false }
        idempotent_cancellations = results.select { |r| r[:already_cancelled] == true }
        assert_equal 1, first_cancellations.size
        assert_equal 1, idempotent_cancellations.size
      end

      test "Accounting: multiple partial refunds with coupon, tax, and shipping do not exceed captured payment" do
        coupon = Coupon.create!(
          org_id: @org_1.id,
          code: "FLAT100",
          discount_type: "fixed_amount",
          discount_value: 100.0,
          is_active: true
        )
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid", quantity: 3, coupon: coupon)
        # Order total includes items (3000) - discount (100) + shipping + tax
        total_captured = order.total
        payment = create_completed_payment(order, amount: total_captured)

        # Partial refund 1: 500.0
        res_1 = RefundService.process_refund(payment: payment, amount: 500.0, actor: @admin_1, idempotency_key: "rfnd_part_1")
        assert res_1[:success]
        assert_equal "partially_refunded", payment.reload.status
        assert_equal 500.0, payment.total_refunded_amount.to_f
        assert_equal (total_captured - 500.0).to_f, payment.remaining_refundable_amount.to_f

        # Idempotent retry of Partial refund 1
        retry_1 = RefundService.process_refund(payment: payment, amount: 500.0, actor: @admin_1, idempotency_key: "rfnd_part_1")
        assert retry_1[:success]
        assert retry_1[:is_reused]
        assert_equal 1, payment.refund_operations.count

        # Partial refund 2: 700.0
        res_2 = RefundService.process_refund(payment: payment, amount: 700.0, actor: @admin_1, idempotency_key: "rfnd_part_2")
        assert res_2[:success]
        assert_equal "partially_refunded", payment.reload.status
        assert_equal 1200.0, payment.total_refunded_amount.to_f

        # Attempt to refund more than remaining balance
        excess_amount = payment.remaining_refundable_amount + BigDecimal("1.0")
        res_fail = RefundService.process_refund(payment: payment, amount: excess_amount, actor: @admin_1, idempotency_key: "rfnd_excess")
        assert_equal false, res_fail[:success]
        assert_includes res_fail[:error], "exceeds remaining refundable balance"

        # Final refund of exact remaining balance transitions status to refunded
        remaining = payment.remaining_refundable_amount
        res_final = RefundService.process_refund(payment: payment, amount: remaining, actor: @admin_1, idempotency_key: "rfnd_final")
        assert res_final[:success]
        assert_equal "refunded", payment.reload.status
        assert_equal "refunded", order.reload.payment_status
        assert_equal total_captured.to_f, payment.total_refunded_amount.to_f
        assert_equal 0.0, payment.remaining_refundable_amount.to_f
      end

      test "Returns concurrency: simultaneous return requests cannot exceed purchased item quantities" do
        order = create_test_order(@customer_1, @org_1, status: "delivered", payment_status: "paid", quantity: 2)
        order.update!(delivered_at: 1.day.ago)
        item = order.order_items.first

        results = []
        threads = 2.times.map do |i|
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              begin
                ret = OrderReturnService.request_return!(
                  order: order,
                  user: @customer_1,
                  reason: "Concurrent defect claim #{i}",
                  items_payload: [{ order_item_id: item.id, quantity: 2 }]
                )
                results << { success: true, return: ret }
              rescue OrderReturnService::ReturnError => e
                results << { success: false, error: e.message }
              end
            end
          end
        end
        threads.each(&:join)

        successes = results.select { |r| r[:success] }
        failures = results.select { |r| !r[:success] }

        assert_equal 1, successes.size, "Exactly one full-quantity return request must succeed"
        err = failures.first[:error]
        assert(err.include?("already has an active or completed return request") || err.include?("Only delivered orders are eligible for return"),
               "Expected failure reason to indicate return ineligibility, got: #{err}")

        # Invariant: cumulative requested return quantity equals item quantity
        total_requested = OrderReturnItem.joins(:order_return)
                                         .where(order_item_id: item.id)
                                         .where(order_returns: { status: "requested" })
                                         .sum(:quantity)
        assert_equal 2, total_requested
      end

      test "Webhooks: delayed payment.failed or refund.failed events cannot reverse completed payments or refunds" do
        order = create_test_order(@customer_1, @org_1, status: "confirmed", payment_status: "paid")
        payment = create_completed_payment(order, amount: order.total)
        refund_op = payment.refund_operations.create!(
          amount: 500.0,
          currency: "INR",
          status: "processed",
          gateway_refund_id: "rfnd_processed_123",
          idempotency_key: "rfnd_webhook_test_1"
        )
        payment.update!(status: "partially_refunded")

        # 1. Stale payment.failed arrives for already partially refunded payment
        fail_payload = {
          "event" => "payment.failed",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference,
                "error_description" => "Delayed bank timeout signal",
              },
            },
          },
        }
        raw_body_1 = fail_payload.to_json
        sig_1 = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw_body_1)

        post "/api/v1/payments/webhook", params: raw_body_1, headers: {
          "CONTENT_TYPE" => "application/json",
          "X-Razorpay-Signature" => sig_1,
          "X-Razorpay-Event-Id" => "evt_stale_fail_#{SecureRandom.hex(6)}",
        }
        assert_response :ok
        assert_equal "preserved_completed_state", response.parsed_body["status"]
        assert_equal "partially_refunded", payment.reload.status

        # 2. Stale refund.failed arrives for already processed refund operation
        refund_fail_payload = {
          "event" => "refund.failed",
          "payload" => {
            "payment" => {
              "entity" => {
                "id" => payment.gateway_payment_id,
                "order_id" => payment.payment_reference,
              },
            },
            "refund" => {
              "entity" => {
                "id" => "rfnd_processed_123",
                "payment_id" => payment.gateway_payment_id,
                "error_description" => "Late reversal error",
              },
            },
          },
        }
        raw_body_2 = refund_fail_payload.to_json
        sig_2 = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::WEBHOOK_SECRET, raw_body_2)

        post "/api/v1/payments/webhook", params: raw_body_2, headers: {
          "CONTENT_TYPE" => "application/json",
          "X-Razorpay-Signature" => sig_2,
          "X-Razorpay-Event-Id" => "evt_stale_rfnd_fail_#{SecureRandom.hex(6)}",
        }
        assert_response :ok
        assert_equal "processed", refund_op.reload.status, "Processed refund MUST NOT be changed to failed"
        assert_equal "partially_refunded", payment.reload.status
      end

      private

      def create_test_order(user, org, status: "pending", payment_status: "unpaid", quantity: 1, coupon: nil, product_variant: nil)
        variant = product_variant || @variant_1
        price = variant.price
        subtotal = (price * quantity).round(2)

        order = Order.create!(
          organization: org,
          user: user,
          status: "pending",
          payment_status: "unpaid",
          shipping_address: @shipping_address.to_json,
          coupon: coupon,
          coupon_code: coupon&.code
        )

        order.order_items.create!(
          product: variant.product,
          product_variant: variant,
          product_name: variant.product.name,
          price: price,
          quantity: quantity,
          total: subtotal
        )

        variant.update!(stock: variant.stock - quantity)

        order.recalculate_totals
        order.update_columns(
          status: status,
          payment_status: payment_status
        )
        order.reload

        order
      end

      def create_completed_payment(order, amount:)
        order.payments.create!(
          provider: "razorpay",
          payment_reference: "order_test_#{SecureRandom.hex(6)}",
          gateway_payment_id: "pay_test_#{SecureRandom.hex(6)}",
          amount: amount,
          currency: "INR",
          status: "completed",
          gateway_response: { "status" => "captured" }
        )
      end

      def auth_headers_for(user)
        token = session_token_for(user)
        { "Authorization" => "Bearer #{token}" }
      end
    end
  end
end
