# frozen_string_literal: true

require "test_helper"

class ApplicationJobTest < ActiveJob::TestCase
  class DeadlockingJob < ApplicationJob
    def perform = raise(ActiveRecord::Deadlocked, "deadlock detected")
  end

  test "a job whose transaction is chosen as a deadlock victim is retried, a few times, then fails" do
    assert_enqueued_with(job: DeadlockingJob) { DeadlockingJob.perform_now }
    clear_enqueued_jobs

    DeadlockingJob.perform_later
    (ApplicationJob::DEADLOCK_ATTEMPTS - 1).times { perform_enqueued_jobs }
    assert_raises(ActiveRecord::Deadlocked) { perform_enqueued_jobs }
    assert_no_enqueued_jobs
  end
end
