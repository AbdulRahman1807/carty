# frozen_string_literal: true

# Reports background work that failed for good since the previous check, so a failed refund,
# capture or email doesn't sit unnoticed in a table: jobs Solid Queue gave up on (its failed
# executions) and emails NotificationDelivery gave up on after every attempt. The report goes to
# Rails.error, which Sentry receives, once per run with counts by job class and email type.
#
# Runs hourly. Each run looks back to when the previous check was queued (Solid Queue keeps
# finished jobs for a day), not a fixed hour, so a run skipped by a deploy or restart loses
# nothing; the first run, or one after a day without checks, looks back a day.
class FailedJobsCheckJob < ApplicationJob
  queue_as :default

  FIRST_RUN_LOOKBACK = 1.day

  # What is reported: the counts are in the report's context.
  class FailedWork < StandardError; end

  def perform
    since = previous_check_at || FIRST_RUN_LOOKBACK.ago
    failed_jobs = SolidQueue::FailedExecution.joins(:job).where(created_at: since..)
                                             .group("solid_queue_jobs.class_name").count
    # updated_at: when it was marked failed, which for a stalled send is minutes after its last attempt.
    failed_emails = NotificationDelivery.failed.where(attempts_count: NotificationDelivery::MAX_ATTEMPTS..)
                                        .where(updated_at: since..).group(:notification_type).count
    return if failed_jobs.empty? && failed_emails.empty?

    message = "Background work failed since #{since.iso8601}: jobs #{failed_jobs.inspect}, emails #{failed_emails.inspect}"
    Rails.logger.error("[FailedJobsCheckJob] #{message}")
    Rails.error.report(FailedWork.new(message), handled: true, severity: :error,
                                                context: { failed_jobs: failed_jobs, failed_emails: failed_emails })
  end

  private

  def previous_check_at
    SolidQueue::Job.where(class_name: self.class.name).where.not(active_job_id: job_id)
                   .where(created_at: FIRST_RUN_LOOKBACK.ago..).maximum(:created_at)
  end
end
