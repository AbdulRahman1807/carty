# frozen_string_literal: true

require "test_helper"

# F40: a reconciliation anomaly (Razorpay reports a refund already recorded against another
# payment) reaches the owner: it is reported to error tracking, the store team is emailed, and it
# sits on the admin "Needs attention" list until the owner marks it resolved.
class Api::V1::Admin::ReconciliationAnomaliesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  setup do
    @store = organizations(:default)
    @store.update_columns(business_settings: (@store.business_settings || {}).merge("order_notification_emails" => ["orders@acme.example"]))
    @owner = users(:admin)
    @order = paid_order(@store, users(:customer))
    @other_order = paid_order(@store, users(:customer))
    @payment = @order.payments.first
    @other_payment = @other_order.payments.first
    ActionMailer::Base.deliveries.clear
  end

  def paid_order(store, customer)
    order = Order.create!(user: customer, organization: store, shipping_address: { email: "riya@example.com" }.to_json)
    order.update_columns(status: "confirmed", payment_status: "paid", total: 500)
    order.payments.create!(provider: "razorpay", payment_reference: "order_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_#{SecureRandom.hex(4)}", amount: 500, currency: "INR", status: "completed")
    order.reload
  end

  def record_anomaly(conflicting: @payment, existing: @other_payment, refund_id: "rfnd_#{SecureRandom.hex(4)}")
    ReconciliationAnomalyRecorder.record!(
      gateway_refund_id: refund_id, anomaly_type: "unique_gateway_refund_id_collision",
      reason: "Gateway refund ID #{refund_id} is already claimed by another refund",
      existing_pay_id: existing&.id, conflicting_pay_id: conflicting&.id
    )
  end

  def other_store_payment
    store = Organization.create!(name: "Other Store", slug: "other-store-#{SecureRandom.hex(3)}", is_active: true)
    customer = User.create!(name: "Other", email_address: "other-#{SecureRandom.hex(3)}@example.com", password: "password123",
                            role: "customer", organization: store)
    paid_order(store, customer).payments.first
  end

  test "an anomaly is reported to error tracking and the store team is emailed each time" do
    first = nil
    assert_error_reported(ReconciliationAnomalyRecorder::AnomalyRecorded) do
      perform_enqueued_jobs { first = record_anomaly }
    end
    assert first.persisted?
    perform_enqueued_jobs { record_anomaly }

    alerts = ActionMailer::Base.deliveries.select { |m| m.subject.include?("Payment needs review") }
    assert_equal 2, alerts.size
    assert_equal ["orders@acme.example"], alerts.first.to
    assert_includes alerts.first.subject, @order.order_number
    assert_match(/already recorded against another payment/, alerts.first.text_part.body.to_s)
  end

  test "the owner sees the store's unresolved anomalies, not another store's" do
    anomaly = record_anomaly
    record_anomaly(conflicting: other_store_payment, existing: nil)

    get "/api/v1/admin/reconciliation_anomalies", headers: auth_headers_for(@owner)

    assert_response :success
    rows = response.parsed_body.dig("data", "data")
    assert_equal [anomaly.id], rows.pluck("id")
    assert_equal anomaly.gateway_refund_id, rows.first["gateway_refund_id"]
    assert_equal [@order.order_number, @other_order.order_number], rows.first["orders"].pluck("order_number")
  end

  test "marking an anomaly resolved records who did it and why, and takes it off the list" do
    anomaly = record_anomaly

    post "/api/v1/admin/reconciliation_anomalies/#{anomaly.id}/resolve",
         params: { resolution_action: "fixed", notes: "Refund belonged to the other order; checked in Razorpay." },
         headers: auth_headers_for(@owner), as: :json

    assert_response :success
    resolution = anomaly.reconciliation_anomaly_resolutions.sole
    assert_equal @owner, resolution.admin_user
    assert_equal "fixed", resolution.resolution_action
    assert_match(/checked in Razorpay/, resolution.notes)

    get "/api/v1/admin/reconciliation_anomalies", headers: auth_headers_for(@owner)
    assert_empty response.parsed_body.dig("data", "data")
  end

  test "resolving needs a note and a known action" do
    anomaly = record_anomaly
    post "/api/v1/admin/reconciliation_anomalies/#{anomaly.id}/resolve", params: { resolution_action: "fixed", notes: " " },
                                                                         headers: auth_headers_for(@owner), as: :json
    assert_response :unprocessable_content
    post "/api/v1/admin/reconciliation_anomalies/#{anomaly.id}/resolve", params: { resolution_action: "shrug", notes: "x" },
                                                                         headers: auth_headers_for(@owner), as: :json
    assert_response :unprocessable_content
    assert_empty anomaly.reconciliation_anomaly_resolutions
  end

  test "an anomaly is resolved once" do
    anomaly = record_anomaly
    2.times do
      post "/api/v1/admin/reconciliation_anomalies/#{anomaly.id}/resolve", params: { resolution_action: "fixed", notes: "ok" },
                                                                           headers: auth_headers_for(@owner), as: :json
    end
    assert_response :conflict
    assert_equal 1, anomaly.reconciliation_anomaly_resolutions.count
  end

  test "another store's anomaly can't be resolved, and staff can't see the list" do
    foreign = record_anomaly(conflicting: other_store_payment, existing: nil)
    post "/api/v1/admin/reconciliation_anomalies/#{foreign.id}/resolve", params: { resolution_action: "fixed", notes: "x" },
                                                                         headers: auth_headers_for(@owner), as: :json
    assert_response :not_found

    get "/api/v1/admin/reconciliation_anomalies", headers: auth_headers_for(users(:staff))
    assert_response :forbidden
  end
end
