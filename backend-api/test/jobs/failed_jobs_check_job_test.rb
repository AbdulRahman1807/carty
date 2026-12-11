# frozen_string_literal: true

require "test_helper"

# F42: background work that failed for good is reported (Rails.error, which Sentry receives) by the
# first check after it failed; and Solid Queue's finished jobs are cleared on a schedule.
class FailedJobsCheckJobTest < ActiveJob::TestCase
  RECURRING = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)

  setup do
    @reports = []
    @subscriber = Object.new
    reports = @reports
    @subscriber.define_singleton_method(:report) { |error, **context| reports << [error, context] }
    Rails.error.subscribe(@subscriber)
  end

  teardown { Rails.error.unsubscribe(@subscriber) }

  def failed_job!(class_name, failed_at: Time.current)
    job = SolidQueue::Job.create!(queue_name: "default", class_name: class_name, arguments: {}, active_job_id: SecureRandom.uuid)
    SolidQueue::FailedExecution.create!(job: job, error: { exception_class: "RuntimeError", message: "boom" }, created_at: failed_at)
  end

  def exhausted_delivery!(last_attempted_at: Time.current, failed_at: last_attempted_at)
    order = Order.create!(user: users(:customer), organization: organizations(:default), status: "confirmed", payment_status: "paid", shipping_address: "{}")
    NotificationDelivery.create!(notification_type: "order_confirmation", record: order, recipient: "a@example.com", status: "failed",
                                 attempts_count: NotificationDelivery::MAX_ATTEMPTS, last_attempted_at: last_attempted_at, last_error: "SMTP down",
                                 updated_at: failed_at)
  end

  # The previous check, as Solid Queue keeps it (finished jobs are kept for a day).
  def previous_check!(at)
    SolidQueue::Job.create!(queue_name: "default", class_name: "FailedJobsCheckJob", arguments: {}, active_job_id: SecureRandom.uuid,
                            created_at: at, finished_at: at)
  end

  test "finished jobs are cleared every hour, in every environment that runs the queue" do
    %w[production development].each do |env|
      task = RECURRING.dig(env, "clear_solid_queue_finished_jobs")
      assert task, "#{env} has no clear task"
      assert_match(/SolidQueue::Job\.clear_finished_in_batches/, task["command"])
      assert_match(/every hour/, task["schedule"])
    end
  end

  test "the check itself runs every hour" do
    assert_equal "FailedJobsCheckJob", RECURRING.dig("production", "failed_jobs_check", "class")
    assert_equal "every hour", RECURRING.dig("production", "failed_jobs_check", "schedule")
  end

  test "jobs that failed since the last check are reported once, by class" do
    previous_check!(1.hour.ago)
    failed_job!("RefundReconciliationJob")
    failed_job!("RefundReconciliationJob")
    failed_job!("CapturePaymentJob")
    failed_job!("RefundReconciliationJob", failed_at: 2.hours.ago) # reported by an earlier run

    FailedJobsCheckJob.perform_now

    assert_equal 1, @reports.size
    error, context = @reports.first
    assert_kind_of FailedJobsCheckJob::FailedWork, error
    assert_equal({ "RefundReconciliationJob" => 2, "CapturePaymentJob" => 1 }, context[:context][:failed_jobs])
  end

  test "emails that gave up after every attempt are reported" do
    previous_check!(1.hour.ago)
    exhausted_delivery!
    exhausted_delivery!(last_attempted_at: 3.hours.ago)

    FailedJobsCheckJob.perform_now

    assert_equal 1, @reports.size
    assert_equal({ "order_confirmation" => 1 }, @reports.first.last[:context][:failed_emails])
  end

  test "nothing new, nothing reported" do
    previous_check!(1.hour.ago)
    failed_job!("CapturePaymentJob", failed_at: 2.hours.ago)
    FailedJobsCheckJob.perform_now
    assert_empty @reports
  end

  test "failures from an hour whose check never ran are reported by the next one" do
    previous_check!(3.hours.ago)
    failed_job!("CapturePaymentJob", failed_at: 2.hours.ago)

    FailedJobsCheckJob.perform_now

    assert_equal({ "CapturePaymentJob" => 1 }, @reports.sole.last[:context][:failed_jobs])
  end

  test "an email marked failed after the last check is reported, however long ago it was last tried" do
    previous_check!(1.hour.ago)
    exhausted_delivery!(last_attempted_at: 70.minutes.ago, failed_at: 50.minutes.ago) # stalled, then given up on

    FailedJobsCheckJob.perform_now

    assert_equal({ "order_confirmation" => 1 }, @reports.sole.last[:context][:failed_emails])
  end

  test "the first check looks back a day" do
    failed_job!("CapturePaymentJob", failed_at: 20.hours.ago)
    failed_job!("CapturePaymentJob", failed_at: 2.days.ago)

    FailedJobsCheckJob.perform_now

    assert_equal({ "CapturePaymentJob" => 1 }, @reports.sole.last[:context][:failed_jobs])
  end

  # NotificationDelivery records and retries a failed email; the queue doesn't keep a failed job for it too.
  test "a failed email is recorded on its delivery, not left as a failed job" do
    order = Order.create!(user: users(:customer), organization: organizations(:default), status: "confirmed", payment_status: "paid",
                          shipping_address: { email: "x@example.com" }.to_json)
    CustomerMailer.stub(:order_confirmation, ->(*) { raise Net::SMTPServerBusy, "busy" }) do
      assert_nothing_raised { NotificationJob.perform_now("order_confirmation", "Order", order.id) }
    end
    delivery = NotificationDelivery.find_by(notification_type: "order_confirmation", record: order)
    assert_equal "failed", delivery.status
    assert_match(/busy/, delivery.last_error)
  end
end
