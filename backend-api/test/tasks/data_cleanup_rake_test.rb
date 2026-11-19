# frozen_string_literal: true

require "test_helper"
require "rake"

class DataCleanupRakeTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)

    Rake.application.rake_require("tasks/data_cleanup") if Rake::Task.tasks.none? { |t| t.name == "data:backfill_anonymize_deleted_user_pii" }
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    # Create a historical deleted user whose order has unredacted PII in snapshot
    @deleted_user = User.create!(
      email_address: "historical_deleted_#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Historical Deleted",
      role: "customer",
      organization: @org,
      deleted_at: 2.days.ago
    )

    @historical_order = Order.create!(
      user: @deleted_user,
      organization: @org,
      order_number: "ORD-HIST-001",
      status: "confirmed",
      subtotal: 100,
      total: 100,
      payment_status: "paid",
      shipping_address: {
        full_name: "Historical Person",
        phone: "9876543299",
        address: "99 Old Road",
        city: "Chennai",
        state: "Tamil Nadu",
        zip_code: "600001",
        country: "IN",
      }.to_json
    )

    @payment = Payment.create!(
      order: @historical_order,
      amount: 100,
      status: "completed",
      payment_reference: "PAY-HIST-001",
      gateway_response: {
        "id" => "pay_hist_123",
        "email" => "historical_person@example.com",
        "contact" => "+919876543299",
        "amount" => 10000,
        "currency" => "INR",
      }
    )

    @notification = NotificationDelivery.create!(
      notification_type: "order_confirmation",
      record_type: "Order",
      record_id: @historical_order.id,
      recipient: "historical_person@example.com",
      status: "delivered"
    )

    # Active user who should NEVER be touched
    @active_user = User.create!(
      email_address: "active_customer_#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123",
      name: "Active Customer",
      role: "customer",
      organization: @org
    )

    @active_order = Order.create!(
      user: @active_user,
      organization: @org,
      order_number: "ORD-ACTV-001",
      status: "confirmed",
      subtotal: 200,
      total: 200,
      payment_status: "paid",
      shipping_address: {
        full_name: "Active Customer",
        phone: "9876543200",
        address: "100 Active Way",
        city: "Delhi",
        state: "Delhi",
        zip_code: "110001",
        country: "IN",
      }.to_json
    )
  end

  teardown do
    ENV.delete("DRY_RUN")
    ENV.delete("ORDER_NUMBER")
    ENV.delete("USER_ID")
    ENV.delete("STORE_SLUG")
    ENV.delete("CONFIRM_PRODUCTION_BACKFILL")
  end

  test "dry-run mode does not mutate records" do
    ENV["DRY_RUN"] = "true"
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    assert_output(/Mode: DRY-RUN/) do
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
    end

    @historical_order.reload
    assert_includes @historical_order.shipping_address, "Historical Person"
    assert_includes @historical_order.shipping_address, "99 Old Road"

    @payment.reload
    assert_equal "historical_person@example.com", @payment.gateway_response["email"]

    @notification.reload
    assert_equal "historical_person@example.com", @notification.recipient
  end

  test "execution mode (DRY_RUN=false) backfills anonymization on confirmed deleted user records only" do
    ENV["DRY_RUN"] = "false"
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    assert_output(/Mode: LIVE EXECUTION/) do
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
    end

    # Historical order of deleted user is sanitized
    @historical_order.reload
    assert_not_includes @historical_order.shipping_address, "Historical Person"
    assert_not_includes @historical_order.shipping_address, "99 Old Road"
    assert_includes @historical_order.shipping_address, "Deleted Customer"
    assert_includes @historical_order.shipping_address, "[REDACTED]"
    assert_includes @historical_order.shipping_address, "Chennai"
    assert_includes @historical_order.shipping_address, "Tamil Nadu"
    assert_equal 100, @historical_order.total

    # Payment metadata is scrubbed
    @payment.reload
    assert_equal "[REDACTED]", @payment.gateway_response["email"]
    assert_equal "[REDACTED]", @payment.gateway_response["contact"]
    assert_equal 10000, @payment.gateway_response["amount"]
    assert_equal "INR", @payment.gateway_response["currency"]

    # Notification delivery recipient is scrubbed
    @notification.reload
    assert_equal "anonymized@deleted.local", @notification.recipient

    # Active user's order and data are 100% untouched
    @active_order.reload
    assert_includes @active_order.shipping_address, "Active Customer"
    assert_includes @active_order.shipping_address, "100 Active Way"
    assert_equal "Active Customer", @active_order.customer_name
  end

  test "ambiguous accounts with placeholder patterns but deleted_at=nil are flagged for audit without being mutated" do
    ambiguous_user = User.create!(
      email_address: "deleted-user-test-#{SecureRandom.hex(4)}@anonymized.local",
      password: "password123",
      password_confirmation: "password123",
      name: "Deleted User",
      role: "customer",
      organization: @org,
      deleted_at: nil # Ambiguous! Must NOT be mutated
    )

    ambiguous_order = Order.create!(
      user: ambiguous_user,
      organization: @org,
      order_number: "ORD-AMB-001",
      status: "confirmed",
      subtotal: 75,
      total: 75,
      payment_status: "paid",
      shipping_address: {
        full_name: "Ambiguous Person",
        phone: "9876543277",
        address: "77 Ambiguous St",
        city: "Hyderabad",
        state: "Telangana",
        zip_code: "500001",
        country: "IN",
      }.to_json
    )

    ENV["DRY_RUN"] = "false"
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    assert_output(/Ambiguous Account.*User ##{ambiguous_user.id}.*Flagged for manual audit \(NOT mutated\)/) do
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
    end

    # Crucial safety check: deleted_at remains nil, active credentials and order address are preserved
    ambiguous_user.reload
    assert_nil ambiguous_user.deleted_at, "Task must NEVER automatically set deleted_at on ambiguous accounts"
    assert ambiguous_user.authenticate("password123"), "Active credentials must NOT be invalidated"

    ambiguous_order.reload
    assert_includes ambiguous_order.shipping_address, "Ambiguous Person"
    assert_includes ambiguous_order.shipping_address, "77 Ambiguous St"
  end

  test "targeted ORDER_NUMBER mode cleans up single order directly including returns and cancellations" do
    return_record = OrderReturn.create!(
      order: @historical_order,
      user: @deleted_user,
      organization: @org,
      status: "requested",
      reason: "Customer personal notes about size",
      admin_notes: "Call customer on 9876543299 for pickup",
      refund_amount: 50,
      requested_at: Time.current
    )

    ENV["DRY_RUN"] = "false"
    ENV["ORDER_NUMBER"] = @historical_order.order_number
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    assert_output(/Targeting single order: #{@historical_order.order_number}/) do
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
    end

    @historical_order.reload
    assert_not_includes @historical_order.shipping_address, "99 Old Road"
    assert_includes @historical_order.shipping_address, "[REDACTED]"

    return_record.reload
    assert_equal "Return requested by customer", return_record.reason
    assert_equal "[REDACTED]", return_record.admin_notes
  end

  test "filter combination rejects order if STORE_SLUG does not match order organization" do
    other_org = Organization.create!(name: "Other Org", slug: "other-org-#{SecureRandom.hex(4)}")

    ENV["DRY_RUN"] = "false"
    ENV["ORDER_NUMBER"] = @historical_order.order_number
    ENV["STORE_SLUG"] = other_org.slug
    Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

    assert_output(/does not belong to store '#{other_org.slug}'/) do
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
    end

    # Historical order must remain untouched
    @historical_order.reload
    assert_includes @historical_order.shipping_address, "99 Old Road"
  end

  test "production guard blocks live backfill unless CONFIRM_PRODUCTION_BACKFILL=true" do
    Rails.stub(:env, ActiveSupport::StringInquirer.new("production")) do
      ENV["DRY_RUN"] = "false"
      Rake::Task["data:backfill_anonymize_deleted_user_pii"].reenable

      assert_output(/\[ABORTED\] Live backfill cannot run in production without CONFIRM_PRODUCTION_BACKFILL=true/) do
        Rake::Task["data:backfill_anonymize_deleted_user_pii"].invoke
      end

      @historical_order.reload
      assert_includes @historical_order.shipping_address, "99 Old Road"
    end
  end
end
